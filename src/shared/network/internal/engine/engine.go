// Package engine owns one active VPN per session. The clients own saved profiles.
package engine

import (
	"context"
	"crypto/tls"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"time"

	"github.com/mikuta0407/secon/internal/config"
	"github.com/mikuta0407/secon/internal/proto"
	"github.com/mikuta0407/secon/internal/transport"
)

type Link struct {
	Device  string `json:"device"`
	Address string `json:"address"`
	Gateway string `json:"gateway"`
	DNS     string `json:"dns"`
}

type Events struct {
	NetworkChanged   <-chan struct{}
	Connected        func(Link) error
	Reconnecting     func() error
	GatewayReachable func(bool) error
}

type attempt func(context.Context, func(Link) error) error

const connectionTimeout = 75 * time.Second

var errTimeout = errors.New("连接超时，请检查网络和 VPN 服务器。")
var errLeaseChanged = errors.New("内网地址或 DNS 已变化")

// Only a previously established connection may retry. Never try another login
// after a server refusal, a trust failure, or a local configuration error.
func transient(err error) bool {
	var server *proto.ServerError
	var certificate *tls.CertificateVerificationError
	if errors.As(err, &server) || errors.As(err, &certificate) || errors.Is(err, transport.ErrPinMismatch) {
		return false
	}
	var network *net.OpError
	return errors.As(err, &network) || errors.Is(err, io.EOF) || errors.Is(err, io.ErrUnexpectedEOF) ||
		errors.Is(err, net.ErrClosed) || errors.Is(err, context.DeadlineExceeded) ||
		errors.Is(err, os.ErrDeadlineExceeded) || errors.Is(err, errLeaseChanged)
}

type client struct {
	req    config.Request
	mac    net.HardwareAddr
	events Events
}

func Run(ctx context.Context, req config.Request, events Events) error {
	if ctx.Err() != nil {
		return nil
	}
	mac, err := deviceMAC()
	if err != nil {
		return fmt.Errorf("无法初始化本机虚拟网卡地址：%w", err)
	}
	c := client{req: req, mac: mac, events: events}
	return supervise(ctx, events, c.session)
}

// No overlapping sessions: attempt returns only after routes, DNS, the device
// and the transport have been torn down. A whole outage shares one deadline.
func supervise(ctx context.Context, events Events, connect attempt) error {
	deadline := time.Now().Add(connectionTimeout)
	var delay time.Duration
	for {
		if ctx.Err() != nil {
			return nil
		}
		if !time.Now().Before(deadline) {
			return errTimeout
		}
		scope, cancel := context.WithCancelCause(ctx)
		timer := time.AfterFunc(time.Until(deadline), func() { cancel(errTimeout) })
		var onlineAt time.Time
		var reportErr error
		err := connect(scope, func(link Link) error {
			if !timer.Stop() {
				return errTimeout
			}
			if scope.Err() != nil {
				return context.Cause(scope)
			}
			reportErr = events.Connected(link)
			if reportErr == nil {
				onlineAt = time.Now()
			}
			return reportErr
		})
		timer.Stop()
		cause := context.Cause(scope)
		cancel(nil)
		var cleanup *CleanupError
		if errors.As(err, &cleanup) {
			return cleanup
		}
		if ctx.Err() != nil {
			return nil
		}
		if reportErr != nil {
			return reportErr
		}
		if cause == errTimeout {
			return errTimeout
		}
		if !transient(err) || (onlineAt.IsZero() && delay == 0) {
			return err
		}
		if !onlineAt.IsZero() {
			// A brief recovery must not renew the budget indefinitely. Check
			// only on loss: the deadline never tears down a working session.
			if delay == 0 || time.Since(onlineAt) >= connectionTimeout {
				deadline = time.Now().Add(connectionTimeout)
				delay = time.Second
			} else if !time.Now().Before(deadline) {
				return errTimeout
			}
			if err := events.Reconnecting(); err != nil {
				return err
			}
		}
		select {
		case <-ctx.Done():
			return nil
		case <-time.After(min(delay, time.Until(deadline))):
		}
		delay = min(2*delay, 8*time.Second)
	}
}

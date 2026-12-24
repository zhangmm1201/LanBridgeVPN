// Package engine owns one active VPN per session. The clients own saved profiles.
package engine

import (
	"context"
	"crypto/tls"
	"errors"
	"io"
	"net"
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
	Connected    func(Link) error
	Reconnecting func() error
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
	return errors.As(err, &network) || errors.Is(err, io.EOF) || errors.Is(err, io.ErrUnexpectedEOF) || errors.Is(err, net.ErrClosed) || errors.Is(err, context.DeadlineExceeded) || errors.Is(err, errLeaseChanged)
}

func Run(ctx context.Context, req config.Request, events Events) error {
	mac := profileMAC("LanBridge")
	return supervise(ctx, events, func(ctx context.Context, ready func(Link) error) error {
		return session(ctx, req, mac, ready)
	})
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
		online := false
		var reportErr error
		err := connect(scope, func(link Link) error {
			if !timer.Stop() {
				return errTimeout
			}
			if scope.Err() != nil {
				return context.Cause(scope)
			}
			reportErr = events.Connected(link)
			online = reportErr == nil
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
		if !transient(err) || (!online && delay == 0) {
			return err
		}
		if online {
			deadline = time.Now().Add(connectionTimeout)
			delay = time.Second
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

package engine

import (
	"context"
	"fmt"
	"net/netip"
	"os"
	"slices"
	"strings"
	"sync"
	"time"

	"github.com/mikuta0407/secon/internal/config"
	"github.com/mikuta0407/secon/internal/l2"
	"github.com/mikuta0407/secon/internal/nic"
	"github.com/mikuta0407/secon/internal/proto"
)

type CleanupError struct{ error }

func NewCleanupError(err error) *CleanupError {
	return &CleanupError{fmt.Errorf("未能确认本地网络设置已恢复：%w", err)}
}

// A session always owns both frame pumps and its network transaction.
func (c *client) runNIC(ctx context.Context, stop context.CancelCauseFunc, sess *proto.Session, ready func(Link) error) (result error) {
	req, mac := c.req, c.mac
	dev, err := nic.Open("LanBridge", mac, 1500)
	if err != nil {
		return err
	}
	hostname, _ := os.Hostname()
	dhcp := l2.NewDHCPClient(mac, hostname, func(f []byte) error { return sess.WriteFrames(f) })
	var wg sync.WaitGroup
	defer func() {
		stop(nil)
		sess.Close()
		dev.Close()
		wg.Wait()
	}()
	// VPN → NIC (自分宛ての DHCP 応答は横取りする)
	wg.Go(func() {
		buf := make([]byte, proto.MaxFrameSize)
		for {
			n, err := sess.ReadFrame(buf)
			if err != nil {
				stop(fmt.Errorf("vpn session: %w", err))
				return
			}
			if dhcp.HandleFrame(buf[:n]) {
				continue
			}
			if err := dev.WriteFrame(buf[:n]); err != nil {
				stop(fmt.Errorf("nic write: %w", err))
				return
			}
		}
	})
	// NIC → VPN
	wg.Go(func() {
		buf := make([]byte, 65536)
		for {
			n, err := dev.ReadFrame(buf)
			if err != nil {
				stop(fmt.Errorf("nic read: %w", err))
				return
			}
			if n > proto.MaxFrameSize {
				continue
			}
			if err := sess.WriteFrames(buf[:n]); err != nil {
				stop(fmt.Errorf("vpn session: %w", err))
				return
			}
		}
	})

	acq, cancel := context.WithTimeout(ctx, 30*time.Second)
	lease, err := dhcp.Acquire(acq)
	cancel()
	if ctx.Err() != nil {
		return context.Cause(ctx)
	}
	if err != nil {
		return err
	}
	defer func() {
		if lease.Server.Is4() {
			// A broken link may leave a writer blocked. Do not let a final
			// DHCP release delay the next session indefinitely.
			limit := time.AfterFunc(time.Second, func() { sess.Close() })
			defer limit.Stop()
			_ = dhcp.Release(lease)
		}
	}()
	peer := nic.HostAddr(sess.RemoteAddr())
	settings, err := nicSettings(req, lease, peer)
	if err != nil {
		return err
	}
	undo, err := nic.Apply(dev, settings, c.events.NetworkChanged)
	if err != nil {
		return err
	}
	defer func() {
		stop(nil)
		if err := undo(); err != nil {
			result = NewCleanupError(err)
		}
	}()
	if ctx.Err() != nil {
		return context.Cause(ctx)
	}
	if err := ready(Link{Device: dev.Name(), Address: lease.IP.String(), Gateway: addrString(settings.Gateway), DNS: strings.Join(addrStrings(settings.DNS), ", ")}); err != nil {
		return err
	}
	if settings.Gateway.Is4() {
		wg.Go(func() {
			if err := monitorGateway(ctx, dev.ProbeGateway, c.events.GatewayReachable); err != nil {
				stop(err) // The client control channel failed.
			}
		})
	}
	for {
		var renew <-chan time.Time
		if lease.Renewable() {
			renew = time.After(time.Until(lease.RenewAt()))
		}
		select {
		case <-ctx.Done():
			return context.Cause(ctx)
		case <-renew:
			rctx, cancel := context.WithDeadline(ctx, lease.Expires())
			next, err := dhcp.Renew(rctx, lease)
			cancel()
			if ctx.Err() != nil {
				return context.Cause(ctx)
			}
			if err != nil {
				return fmt.Errorf("dhcp renew: %w", err)
			}
			newSettings, err := nicSettings(req, next, peer)
			if err != nil {
				return err
			}
			if newSettings.Address != settings.Address || newSettings.Gateway != settings.Gateway ||
				newSettings.MTU != settings.MTU || !slices.Equal(newSettings.DNS, settings.DNS) ||
				!slices.Equal(newSettings.DNSDomains, settings.DNSDomains) {
				return errLeaseChanged
			}
			lease = next
		}
	}
}

// Combine administrator overrides with DHCP without modifying the original lease.
func nicSettings(req config.Request, l *l2.Lease, peer netip.Addr) (nic.Settings, error) {
	s := nic.Settings{Address: l.IP, Gateway: l.Router, MTU: l.MTU, Peer: peer, DNSDomains: req.Domains}
	if req.Gateway != "" {
		g, err := netip.ParseAddr(req.Gateway)
		if err != nil || !g.Is4() || !l.IP.Contains(g) || g == l.IP.Addr() {
			return s, fmt.Errorf("网关必须是 VPN 子网 %s 内的其他地址", l.IP.Masked())
		}
		s.Gateway = g
	}
	for _, network := range req.Networks {
		prefix, err := netip.ParsePrefix(network)
		if err != nil {
			return s, err
		}
		s.Routes = append(s.Routes, prefix)
	}
	s.DNS = l.DNS
	if len(req.DNS) > 0 {
		s.DNS = nil
		for _, raw := range req.DNS {
			a, err := netip.ParseAddr(raw)
			if err != nil {
				return s, err
			}
			s.DNS = append(s.DNS, a)
		}
	}
	if len(s.DNSDomains) == 0 {
		domain := strings.TrimSuffix(strings.TrimSpace(l.Domain), ".")
		if len(s.DNS) > 0 && nic.InternalDomain(domain) {
			s.DNSDomains = []string{domain}
		} else {
			s.DNS = nil
		}
	} else if len(s.DNS) == 0 {
		return s, fmt.Errorf("VPN 未分配 DNS，请在高级设置中填写 DNS 服务器")
	}
	return s, nil
}

func addrString(a netip.Addr) string {
	if !a.IsValid() {
		return ""
	}
	return a.String()
}

func addrStrings(as []netip.Addr) []string {
	var out []string
	for _, a := range as {
		out = append(out, a.String())
	}
	return out
}

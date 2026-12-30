// Package nic は OS の仮想 NIC (macOS: utun, Windows: Wintun) とアドレス・経路・DNS 設定を扱う。
package nic

import (
	"errors"
	"net"
	"net/netip"
)

// Device は Ethernet フレームを送受信する仮想 NIC。
// macOS の utun のように L3 しか扱えない OS では実装側で L2 をエミュレートする。
type Device interface {
	Name() string
	ReadFrame([]byte) (int, error)
	WriteFrame([]byte) error
	ProbeGateway(refreshARP bool) (echo, traffic <-chan struct{})
	Close() error
}

// Settings は VPN 接続後に OS へ設定する内容。
type Settings struct {
	Address    netip.Prefix
	Gateway    netip.Addr
	Peer       netip.Addr // The live VPN socket must never route back into the tunnel.
	MTU        int
	Routes     []netip.Prefix
	DNS        []netip.Addr
	DNSDomains []string
}

// Undo is the same on failure, user disconnect and network loss. Always try all
// steps, even if removing one of the routes or DNS settings fails.
type Undo func() error
type rollback []Undo

func (r rollback) run() error {
	var errs []error
	for i := len(r) - 1; i >= 0; i-- {
		if err := r[i](); err != nil {
			errs = append(errs, err)
		}
	}
	return errors.Join(errs...)
}
func (r rollback) fail(cause error) (Undo, error) { return nil, errors.Join(cause, r.run()) }

// viaGateway は経路 p を VPN 側ゲートウェイ経由にすべきか。
// p が自分のサブネットに収まる (サブネット以下の広さ) ならゲートウェイ不要 (直接届く)。
func viaGateway(addr netip.Prefix, p netip.Prefix) bool {
	return !(addr.Masked().Contains(p.Addr()) && p.Bits() >= addr.Bits())
}

// HostAddr は net.Addr から IP を取り出す。
func HostAddr(a net.Addr) netip.Addr {
	if ap, err := netip.ParseAddrPort(a.String()); err == nil {
		return ap.Addr().Unmap()
	}
	return netip.Addr{}
}

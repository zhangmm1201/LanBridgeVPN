package l2

import (
	"bytes"
	"crypto/rand"
	"encoding/binary"
	"net/netip"
	"sync"
)

type gatewayProbe struct {
	local   netip.Prefix
	gateway netip.Addr
	token   [24]byte // ICMP identifier, sequence and payload, unique per probe
	echo    chan struct{}
	traffic chan struct{}
	gotEcho sync.Once
	gotData sync.Once
}

// ProbeGateway uses the same ARP cache and frame pump as application traffic.
// A matching echo proves ping support; routed unicast data only proves liveness.
func (e *Emulator) ProbeGateway(refreshARP bool) (echo, traffic <-chan struct{}) {
	e.mu.Lock()
	local, gw := e.addr, e.gw
	e.mu.Unlock()
	if !gw.Is4() || !local.Contains(gw) || gw == local.Addr() ||
		local.Bits() < 31 && (gw == local.Masked().Addr() || gw == broadcastOf(local)) {
		return nil, nil
	}
	p := &gatewayProbe{local: local, gateway: gw, echo: make(chan struct{}), traffic: make(chan struct{})}
	rand.Read(p.token[:])
	ip := make([]byte, ipv4HeaderLen+4+len(p.token))
	ip[0], ip[8], ip[9] = 0x45, 64, 1
	binary.BigEndian.PutUint16(ip[2:4], uint16(len(ip)))
	copy(ip[12:16], local.Addr().AsSlice())
	copy(ip[16:20], gw.AsSlice())
	binary.BigEndian.PutUint16(ip[10:12], ^checksum(ip[:ipv4HeaderLen], 0))
	icmp := ip[ipv4HeaderLen:]
	icmp[0] = 8 // Echo Request
	copy(icmp[4:], p.token[:])
	binary.BigEndian.PutUint16(icmp[2:4], ^checksum(icmp, 0))

	e.probe.Store(p)
	if f := e.toVPN(ip, refreshARP); f != nil {
		e.enqueue(f)
	}
	return p.echo, p.traffic
}

// Only consume our own Echo Reply. Broadcasts, ARP, ICMP errors and stale
// replies must not keep an otherwise black-holed tunnel alive.
func (p *gatewayProbe) observe(ip []byte) bool {
	if len(ip) < ipv4HeaderLen || ip[0]>>4 != 4 || netip.AddrFrom4([4]byte(ip[16:20])) != p.local.Addr() {
		return false
	}
	ihl, total := int(ip[0]&15)*4, int(binary.BigEndian.Uint16(ip[2:4]))
	if ihl < ipv4HeaderLen || total < ihl || total > len(ip) {
		return false
	}
	src := netip.AddrFrom4([4]byte(ip[12:16]))
	switch ip[9] {
	case 6, 17: // TCP or UDP arriving via the gateway
		if src == p.gateway || !p.local.Contains(src) {
			p.gotData.Do(func() { close(p.traffic) })
		}
	case 1:
		if src != p.gateway || total-ihl != 4+len(p.token) || binary.BigEndian.Uint16(ip[6:8])&0x3fff != 0 {
			return false
		}
		icmp := ip[ihl:total]
		if icmp[0] == 0 && icmp[1] == 0 && bytes.Equal(icmp[4:], p.token[:]) && checksum(icmp, 0) == 0xffff {
			p.gotEcho.Do(func() { close(p.echo) })
			return true
		}
	}
	return false
}

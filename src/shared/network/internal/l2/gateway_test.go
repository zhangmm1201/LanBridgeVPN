package l2

import (
	"bytes"
	"encoding/binary"
	"net"
	"net/netip"
	"testing"
)

func TestGatewayProbeThroughTunnel(t *testing.T) {
	me, router := net.HardwareAddr{2, 1, 2, 3, 4, 5}, net.HardwareAddr{2, 1, 2, 3, 4, 6}
	local, gw := netip.MustParsePrefix("10.20.0.5/24"), netip.MustParseAddr("10.20.0.1")
	e := NewEmulator(me)
	e.SetIPv4(local, gw)
	echo, traffic := e.ProbeGateway(false)
	if req := recv(t, e); !bytes.Equal(req, arpPacket(1, me, local.Addr(), nil, gw)) {
		t.Fatal("probe did not resolve the configured gateway")
	}
	e.FromVPN(arpPacket(2, router, gw, me, local.Addr()))
	f := recv(t, e)
	ip := f[ethHeaderLen:]
	icmp := ip[ipv4HeaderLen:]
	if !bytes.Equal(f[:6], router) || !bytes.Equal(f[6:12], me) || ip[9] != 1 ||
		!bytes.Equal(ip[12:16], local.Addr().AsSlice()) || !bytes.Equal(ip[16:20], gw.AsSlice()) ||
		int(binary.BigEndian.Uint16(ip[2:4])) != len(ip) || icmp[0] != 8 ||
		checksum(ip[:ipv4HeaderLen], 0) != 0xffff || checksum(icmp, 0) != 0xffff {
		t.Fatalf("bad gateway echo request: %x", f)
	}
	copy(f[:6], me)
	copy(f[6:12], router)
	copy(ip[12:16], gw.AsSlice())
	copy(ip[16:20], local.Addr().AsSlice())
	icmp[0] = 0
	repair := func() {
		clear(icmp[2:4])
		binary.BigEndian.PutUint16(icmp[2:4], ^checksum(icmp, 0))
	}
	icmp[4] ^= 1
	repair()
	if e.FromVPN(f) == nil {
		t.Fatal("swallowed another application's ping")
	}
	p := UDPPacket{SrcMAC: router, DstMAC: BroadcastMAC, SrcIP: gw, DstIP: local.Addr(), SrcPort: 53, DstPort: 50000}
	e.FromVPN(BuildUDP(p))
	p.DstMAC, p.DstIP = me, netip.MustParseAddr("10.20.0.6")
	e.FromVPN(BuildUDP(p))
	select {
	case <-echo:
		t.Fatal("unrelated ICMP counted as a reply")
	case <-traffic:
		t.Fatal("ARP, broadcast or unrelated traffic counted as reachability")
	default:
	}
	p.DstIP = local.Addr()
	if e.FromVPN(BuildUDP(p)) == nil {
		t.Fatal("swallowed application traffic")
	}
	select {
	case <-traffic:
	default:
		t.Fatal("missed unicast traffic")
	}
	icmp[4] ^= 1
	repair()
	if e.FromVPN(f) != nil {
		t.Fatal("probe reply leaked to the OS")
	}
	select {
	case <-echo:
	default:
		t.Fatal("missed gateway reply")
	}
	next, _ := e.ProbeGateway(false)
	e.FromVPN(f)
	select {
	case <-next:
		t.Fatal("previous reply satisfied a new probe")
	default:
	}
}

func TestGatewayRefreshKeepsWorkingMACUntilReply(t *testing.T) {
	me := net.HardwareAddr{2, 1, 2, 3, 4, 5}
	old, next := net.HardwareAddr{2, 1, 2, 3, 4, 6}, net.HardwareAddr{2, 1, 2, 3, 4, 7}
	local, gw := netip.MustParsePrefix("10.20.0.5/24"), netip.MustParseAddr("10.20.0.1")
	e := NewEmulator(me)
	e.SetIPv4(local, gw)
	e.FromVPN(arpPacket(2, old, gw, me, local.Addr()))
	echo, traffic := e.ProbeGateway(true)
	if !bytes.Equal(recv(t, e), arpPacket(1, me, local.Addr(), nil, gw)) {
		t.Fatal("no ARP refresh for a cached gateway")
	}
	if !bytes.Equal(recv(t, e)[:6], old) {
		t.Fatal("refresh interrupted existing traffic")
	}
	e.FromVPN(arpPacket(2, next, gw, me, local.Addr()))
	select {
	case <-echo:
		t.Fatal("ARP is not an echo reply")
	case <-traffic:
		t.Fatal("ARP is not a routed response")
	default:
	}
	if f := e.ToVPN(ipPacket("10.20.0.5", "10.21.0.1")); len(f) < 6 || !bytes.Equal(f[:6], next) {
		t.Fatal("did not switch to the newly resolved gateway")
	}
}

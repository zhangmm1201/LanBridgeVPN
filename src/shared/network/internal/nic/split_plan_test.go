package nic

import (
	"net/netip"
	"slices"
	"testing"
)

func TestSplitDestinations(t *testing.T) {
	prefix := netip.MustParsePrefix
	addr := netip.MustParseAddr
	s := Settings{Address: prefix("172.23.8.9/24"), Gateway: addr("172.23.8.1"), Routes: []netip.Prefix{prefix("172.23.8.0/24"), prefix("10.88.0.0/16")}, DNSDomains: []string{"corp.example"}, DNS: []netip.Addr{addr("10.88.0.2"), addr("172.23.8.12"), addr("192.168.5.53"), addr("192.168.5.53"), addr("192.0.2.53")}}
	got, err := splitRoutes(s)
	if err != nil || !slices.Equal(got, []netip.Prefix{prefix("10.88.0.0/16"), prefix("192.168.5.53/32")}) {
		t.Fatalf("unexpected routes: %v, %v", got, err)
	}
	s.DNSDomains = nil
	if got, err = splitRoutes(s); err != nil || len(got) != 1 {
		t.Fatal("unscoped DNS changed routing")
	}
	for _, bad := range []string{"0.0.0.0/0", "128.0.0.0/1", "192.168.0.0/15", "10.1.1.0/8", "::/0"} {
		s.Routes = []netip.Prefix{prefix(bad)}
		if _, err = splitRoutes(s); err == nil {
			t.Fatal("unexpected route", bad)
		}
	}
	s.Routes = nil
	s.Gateway = netip.Addr{}
	s.DNSDomains = []string{"corp.example"}
	if _, err = splitRoutes(s); err == nil {
		t.Fatal("remote DNS without gateway accepted")
	}
	s.DNSDomains = nil
	s.Routes = []netip.Prefix{prefix("0.0.0.0/0")}
	if _, err = splitRoutes(s); err == nil {
		t.Fatal("default gateway accepted")
	}
}

func TestSameSubnetAndPeer(t *testing.T) {
	s := Settings{Address: netip.MustParsePrefix("10.42.1.5/24"), Routes: []netip.Prefix{netip.MustParsePrefix("10.42.1.0/24"), netip.MustParsePrefix("10.42.1.16/28")}}
	if routes, err := splitRoutes(s); err != nil || len(routes) != 1 {
		t.Fatalf("on-link routes should not require gateway: %v %v", routes, err)
	}
	s.Peer = netip.MustParseAddr("10.42.1.6")
	if _, err := splitRoutes(s); err == nil {
		t.Fatal("tunnel would swallow peer")
	}
	s.Peer = netip.MustParseAddr("192.168.5.53")
	s.Gateway = netip.MustParseAddr("10.42.1.1")
	s.DNS = []netip.Addr{s.Peer}
	s.DNSDomains = []string{"office.example"}
	if _, err := splitRoutes(s); err == nil {
		t.Fatal("DNS route would swallow peer")
	}
}

package engine

import (
	"net/netip"
	"testing"

	"github.com/mikuta0407/secon/internal/config"
	"github.com/mikuta0407/secon/internal/l2"
)

func TestDHCPOverrides(t *testing.T) {
	lease := &l2.Lease{IP: netip.MustParsePrefix("172.20.2.5/24"), DNS: []netip.Addr{netip.MustParseAddr("172.20.2.53")}, Domain: "corp.example."}
	s, err := nicSettings(config.Request{}, lease, netip.Addr{})
	if err != nil || len(s.DNS) != 1 || len(s.DNSDomains) != 1 || s.DNSDomains[0] != "corp.example" {
		t.Fatal(s, err)
	}
	req := config.Request{Networks: []string{"10.0.0.0/8"}, Gateway: "172.20.2.1", Domains: []string{"lab.example"}, DNS: []string{"10.20.2.53"}}
	s, err = nicSettings(req, lease, netip.Addr{})
	if err != nil || s.Gateway.String() != req.Gateway || s.DNS[0].String() != req.DNS[0] || s.DNSDomains[0] != req.Domains[0] || lease.Router.IsValid() {
		t.Fatal(s, err)
	}
	for _, bad := range []string{"172.20.2.5", "192.168.1.1"} {
		req.Gateway = bad
		if _, err := nicSettings(req, lease, netip.Addr{}); err == nil {
			t.Fatal("bad gateway", bad)
		}
	}
	lease.DNS = nil
	if _, err := nicSettings(config.Request{Domains: req.Domains}, lease, netip.Addr{}); err == nil {
		t.Fatal("required DNS not enforced")
	}
	s, err = nicSettings(config.Request{}, lease, netip.Addr{})
	if err != nil || len(s.DNSDomains) > 0 {
		t.Fatal("DHCP domain without a DNS server installed", err)
	}
}

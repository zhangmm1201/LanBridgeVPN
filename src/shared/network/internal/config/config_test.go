package config

import (
	"encoding/json"
	"strings"
	"testing"
)

func TestIgnoresLegacyRouting(t *testing.T) {
	r, err := Decode([]byte(`{"server":"vpn.example.org:443","hub":"Office","user":"alice","password":"test","default_gateway":true,"dns":["192.0.2.53"],"routes":["10.0.0.0/8"],"dns_domains":["example.org"]}`))
	if err != nil || len(r.Networks) != 0 || len(r.Domains) != 0 || len(r.DNS) != 1 {
		t.Fatalf("unexpected routing policy: %v", err)
	}
	var payload map[string]any
	data, _ := json.Marshal(r)
	json.Unmarshal(data, &payload)
	if payload["default_gateway"] != nil || payload["routes"] != nil || payload["dns_domains"] != nil {
		t.Fatal("split rules survived")
	}
	for _, k := range []string{"gateway", "dns", "cert_sha256"} {
		invalid := r
		switch k {
		case "gateway":
			invalid.Gateway = "test"
		case "dns":
			invalid.DNS = []string{"not-ip"}
		case "cert_sha256":
			invalid.CertSHA256 = "bad"
		}
		b, _ := json.Marshal(invalid)
		if _, err := Decode(b); err == nil {
			t.Errorf("invalid %s", k)
		}
	}
}
func TestIntranetOnly(t *testing.T) {
	r := Request{Server: "192.0.2.21:992", Hub: "Research", User: "alice", Password: "example", Networks: []string{"10.0.0.0/8", "10.0.0.0/8", "172.16.0.0/12", "192.168.1.0/24"}, Domains: []string{"Corp.Example.", "corp.example"}}
	parse := func(r Request) (Request, error) { b, _ := json.Marshal(r); return Decode(b) }
	got, err := parse(r)
	if err != nil || len(got.Networks) != 3 || len(got.Domains) != 1 || got.Domains[0] != "corp.example" {
		t.Fatalf("invalid intranet profile: %v", err)
	}
	for _, raw := range []string{"0.0.0.0/0", "128.0.0.0/1", "10.0.0.0/7", "10.1.2.3/8", "8.8.8.8/32", "172.16.0.0/11", "192.168.0.0/15", "::/0"} {
		bad := r
		bad.Networks = []string{raw}
		if _, err := parse(bad); err == nil {
			t.Errorf("accepted %s", raw)
		}
	}
	for _, d := range []string{".", "", "com", "*.example.com", "vpn.example.org\nquit", "https://example.org", "10.0.0.1"} {
		bad := r
		bad.Domains = []string{d}
		if _, err := parse(bad); err == nil {
			t.Errorf("accepted domain %q", d)
		}
	}
}

func TestInputBoundaries(t *testing.T) {
	req := Request{Server: "vpn.example:443", User: strings.Repeat("a", 1024), Hub: "demo", Password: strings.Repeat("x", 8192)}
	payload, _ := json.Marshal(req)
	if _, err := Decode(payload); err != nil {
		t.Fatal(err)
	}
	for _, edit := range []func(*Request){
		func(r *Request) { r.Hub = "lab\x00test" }, func(r *Request) { r.User += "a" }, func(r *Request) { r.Password += "x" },
		func(r *Request) {
			for range 33 {
				r.DNS = append(r.DNS, "10.1.2.3")
			}
		},
		func(r *Request) { r.Server = "vpn.example:+443" },
	} {
		bad := req
		edit(&bad)
		data, _ := json.Marshal(bad)
		if _, err := Decode(data); err == nil {
			t.Fatal("invalid field accepted")
		}
	}
	if _, err := Decode(append(payload, []byte(strings.Repeat(" ", MaxRequestBytes-len(payload)+1))...)); err == nil {
		t.Fatal("oversize request accepted")
	}
}

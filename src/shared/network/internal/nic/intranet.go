package nic

import (
	"net/netip"
	"regexp"
)

const MaxEntries = 32

var internalDomain = regexp.MustCompile(`(?i)^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)+$`)

// PrivateNetwork accepts only prefixes wholly contained in RFC 1918 space.
func PrivateNetwork(p netip.Prefix) bool {
	for _, block := range []string{"10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16"} {
		allowed := netip.MustParsePrefix(block)
		if p.Bits() >= allowed.Bits() && allowed.Contains(p.Addr()) {
			return true
		}
	}
	return false
}

// InternalDomain is also applied to DHCP values before passing them to scutil.
func InternalDomain(d string) bool {
	_, err := netip.ParseAddr(d)
	return err != nil && len(d) <= 253 && internalDomain.MatchString(d)
}

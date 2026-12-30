package nic

import (
	"errors"
	"net/netip"
	"slices"
)

var ErrRouteConflict = errors.New("网段与已有路由冲突")

// A point-to-point adapter handles its own subnet. Only explicitly requested
// private prefixes and otherwise unreachable private DNS hosts need extra routes.
func splitRoutes(s Settings) ([]netip.Prefix, error) {
	if !PrivateNetwork(s.Address.Masked()) {
		return nil, errors.New("VPN 必须使用私有 IPv4 子网，不能设置默认路由")
	}
	if len(s.Routes) > MaxEntries || len(s.DNSDomains) > MaxEntries {
		return nil, errors.New("内网网段和内网域名各限 32 项")
	}
	if s.Address.Contains(s.Peer) {
		return nil, errors.New("VPN 服务器地址与隧道子网冲突")
	}
	var routes []netip.Prefix
	for _, p := range s.Routes {
		if !PrivateNetwork(p) || p != p.Masked() {
			return nil, errors.New("请使用私有 IPv4 网段的网络地址")
		}
		if p != s.Address.Masked() && !slices.Contains(routes, p) {
			routes = append(routes, p)
		}
	}
	if len(s.DNSDomains) > 0 {
		if len(s.DNS) == 0 || len(s.DNS) > MaxEntries {
			return nil, errors.New("内网 DNS 地址数量无效")
		}
		for _, d := range s.DNSDomains {
			if !InternalDomain(d) {
				return nil, errors.New("内网域名格式错误")
			}
		}
		for _, a := range s.DNS {
			if !a.Is4() || !a.IsGlobalUnicast() {
				return nil, errors.New("内网 DNS 无效")
			}
			if !a.IsPrivate() || s.Address.Contains(a) || slices.ContainsFunc(routes, func(p netip.Prefix) bool { return p.Contains(a) }) {
				continue
			}
			routes = append(routes, netip.PrefixFrom(a, 32))
		}
	}
	for _, r := range routes {
		if r.Contains(s.Peer) {
			return nil, errors.New("内网路由不能覆盖 VPN 服务器地址")
		}
		if viaGateway(s.Address, r) && (!s.Gateway.Is4() || !s.Address.Contains(s.Gateway) || s.Gateway == s.Address.Addr()) {
			return nil, errors.New("跨网段访问需要有效的内网网关")
		}
	}
	return routes, nil
}

// Apply validates the complete plan before either platform changes system settings.
func Apply(dev Device, s Settings, changes <-chan struct{}) (Undo, error) {
	routes, err := splitRoutes(s)
	if err != nil {
		return nil, err
	}
	return applyPlatform(dev, s, routes, changes)
}

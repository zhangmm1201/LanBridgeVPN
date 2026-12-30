package nic

import (
	"errors"
	"fmt"
	"net/netip"
	"slices"
	"time"
	"unsafe"

	"golang.org/x/sys/windows"
)

var ipHelper = windows.NewLazySystemDLL("iphlpapi.dll")

func ipCall(proc string, row unsafe.Pointer) error {
	code, _, _ := ipHelper.NewProc(proc).Call(uintptr(row))
	if code != 0 {
		return fmt.Errorf("%s: %w", proc, windows.Errno(code))
	}
	return nil
}
func rawAddress(a netip.Addr) windows.RawSockaddrInet {
	var v windows.RawSockaddrInet
	*(*windows.RawSockaddrInet4)(unsafe.Pointer(&v)) = windows.RawSockaddrInet4{Family: windows.AF_INET, Addr: a.As4()}
	return v
}
func checkConflicts(luid uint64, dest []netip.Prefix) error {
	var table *windows.MibIpForwardTable2
	if err := windows.GetIpForwardTable2(windows.AF_INET, &table); err != nil {
		return err
	}
	defer windows.FreeMibTable(unsafe.Pointer(table))
	for _, r := range table.Rows() {
		if r.InterfaceLuid == luid {
			continue
		}
		ip := (*windows.RawSockaddrInet4)(unsafe.Pointer(&r.DestinationPrefix.Prefix)).Addr
		p := netip.PrefixFrom(netip.AddrFrom4(ip), int(r.DestinationPrefix.PrefixLength))
		if slices.Contains(dest, p) {
			return fmt.Errorf("%w: %s", ErrRouteConflict, p)
		}
	}
	return nil
}
func applyPlatform(dev Device, s Settings, routes []netip.Prefix, _ <-chan struct{}) (Undo, error) {
	d, ok := dev.(*winDevice)
	if !ok {
		return nil, errors.New("网卡类型错误")
	}
	var err error
	if err = checkConflicts(d.luid, append(slices.Clone(routes), s.Address.Masked())); err != nil {
		return nil, err
	}
	row := windows.MibIpInterfaceRow{Family: windows.AF_INET, InterfaceLuid: d.luid}
	for i := 0; i < 50; i++ {
		if err = windows.GetIpInterfaceEntry(&row); err == nil {
			break
		}
		time.Sleep(100 * time.Millisecond)
	}
	if err != nil {
		return nil, fmt.Errorf("虚拟网卡未就绪：%w", err)
	}
	row.SitePrefixLength = 0
	row.DadTransmits = 0
	row.RouterDiscoveryBehavior = 0
	row.DisableDefaultRoutes = 1
	row.NlMtu = 1500
	if s.MTU >= 576 && s.MTU < 1500 {
		row.NlMtu = uint32(s.MTU)
	}
	if err = ipCall("SetIpInterfaceEntry", unsafe.Pointer(&row)); err != nil {
		return nil, err
	}
	var actions rollback
	var ip windows.MibUnicastIpAddressRow
	ipHelper.NewProc("InitializeUnicastIpAddressEntry").Call(uintptr(unsafe.Pointer(&ip)))
	ip.InterfaceLuid = d.luid
	ip.OnLinkPrefixLength = uint8(s.Address.Bits())
	*(*windows.RawSockaddrInet)(unsafe.Pointer(&ip.Address)) = rawAddress(s.Address.Addr())
	ip.DadState = 4 // IpDadStatePreferred; this interface has a single peer.
	if err = ipCall("CreateUnicastIpAddressEntry", unsafe.Pointer(&ip)); err != nil {
		return nil, err
	}
	actions = append(actions, func() error { return ipCall("DeleteUnicastIpAddressEntry", unsafe.Pointer(&ip)) })
	d.emu.SetIPv4(s.Address, s.Gateway)
	for _, p := range routes {
		var r windows.MibIpForwardRow2
		ipHelper.NewProc("InitializeIpForwardEntry").Call(uintptr(unsafe.Pointer(&r)))
		r.InterfaceLuid = d.luid
		r.Metric = 1
		r.Protocol = windows.MIB_IPPROTO_NETMGMT
		r.DestinationPrefix = windows.IpAddressPrefix{Prefix: rawAddress(p.Addr()), PrefixLength: uint8(p.Bits())}
		// Wintun transports L3 packets: the emulator selects the L2 gateway.
		r.NextHop = rawAddress(netip.IPv4Unspecified())
		if err = ipCall("CreateIpForwardEntry2", unsafe.Pointer(&r)); err != nil {
			return actions.fail(fmt.Errorf("添加内网路由 %s：%w", p, err))
		}
		actions = append(actions, func() error { return ipCall("DeleteIpForwardEntry2", unsafe.Pointer(&r)) })
		if err = windows.GetIpForwardEntry2(&r); err != nil {
			return actions.fail(err)
		}
	}
	if len(s.DNSDomains) > 0 {
		if err = applyDNS(s); err != nil {
			return actions.fail(err)
		}
		actions = append(actions, CleanDNS)
	}
	return actions.run, nil
}

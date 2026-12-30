package nic

import (
	"context"
	"errors"
	"net"
	"net/netip"
	"os/exec"
	"strings"
	"syscall"
	"time"
)

// Exact prefix -> whether this utun owns the route. Absence alone allows add.
type routeTable map[netip.Prefix]bool

// A default route or a less specific match from "route get" doesn't establish
// ownership. Use the actual prefix and interface index from the kernel.
func readRoutes(index int) (routeTable, error) {
	data, err := syscall.RouteRIB(syscall.NET_RT_DUMP, 0)
	if err != nil {
		return nil, err
	}
	rows, err := syscall.ParseRoutingMessage(data)
	if err != nil {
		return nil, err
	}
	table := make(routeTable)
	for _, row := range rows {
		r, ok := row.(*syscall.RouteMessage)
		if !ok || r.Header.Flags&(syscall.RTF_WASCLONED|syscall.RTF_IFSCOPE) != 0 ||
			r.Header.Addrs&syscall.RTA_DST == 0 || len(r.Data) < 2 || r.Data[1] != syscall.AF_INET {
			continue
		}
		addrs, err := syscall.ParseRoutingSockaddr(r)
		if err != nil {
			return nil, err
		}
		dst, ok := addrs[syscall.RTAX_DST].(*syscall.SockaddrInet4)
		if !ok {
			continue
		}
		bits := 32
		if r.Header.Flags&syscall.RTF_HOST == 0 {
			mask, ok := addrs[syscall.RTAX_NETMASK].(*syscall.SockaddrInet4)
			if !ok {
				continue
			}
			bits, _ = net.IPMask(mask.Addr[:]).Size()
		}
		p := netip.PrefixFrom(netip.AddrFrom4(dst.Addr), bits).Masked()
		table[p] = int(r.Header.Index) == index
	}
	return table, nil
}

func resolverMissing(ctx context.Context, key string) (bool, error) {
	ctx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, "scutil")
	cmd.Stdin = strings.NewReader("list ^" + key + "$\n")
	out, err := cmd.CombinedOutput()
	if err != nil {
		return false, err
	}
	switch strings.TrimSpace(string(out)) {
	case "no keys.":
		return true, nil
	case "subKey [0] = " + key:
		return false, nil
	default:
		return false, errors.New("未能确认内网 DNS 设置")
	}
}

func (u *utun) repair(ctx context.Context, s Settings, routes []netip.Prefix) error {
	table, err := u.routes()
	if err != nil {
		return err
	}
	var problems []error
	for _, p := range routes {
		if ctx.Err() != nil {
			return ctx.Err()
		}
		if _, exists := table[p]; exists {
			continue // Includes prefixes now owned by another interface.
		}
		if err := changeRoute(ctx, "add", p, u.name); err != nil {
			problems = append(problems, err)
		}
	}
	if len(s.DNSDomains) > 0 {
		key := dnsKeyPrefix + u.name + "/DNS"
		missing, err := resolverMissing(ctx, key)
		if err == nil && missing {
			err = setDNS(ctx, key, s.DNS, s.DNSDomains)
		}
		problems = append(problems, err)
	}
	return errors.Join(problems...)
}

// Coalesce a burst of path notifications. Retry a failed snapshot once after
// the network settles, without ever making a path event a transport failure.
func watchNetwork(changes <-chan struct{}, repair func(context.Context) error) Undo {
	ctx, cancel := context.WithCancel(context.Background())
	done := make(chan struct{})
	go func() {
		defer close(done)
		var next <-chan time.Time
		retry := false
		for {
			select {
			case <-ctx.Done():
				return
			case _, ok := <-changes:
				if !ok {
					return
				}
				if next == nil {
					next = time.After(time.Second)
				}
				retry = true
			case <-next:
				next = nil
				if ctx.Err() != nil {
					return
				}
				if err := repair(ctx); err != nil && retry {
					retry = false
					next = time.After(3 * time.Second)
				}
			}
		}
	}()
	return func() error {
		cancel()
		<-done
		return nil
	}
}

package nic

import (
	"bufio"
	"bytes"
	"context"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"os/exec"
	"regexp"
	"strings"
	"time"
)

func commandError(cmd string, out []byte, err error) error {
	message := strings.TrimSpace(string(out))
	if err == nil {
		return fmt.Errorf("%s: %s", cmd, message)
	}
	if message == "" {
		return fmt.Errorf("%s: %w", cmd, err)
	}
	return fmt.Errorf("%s: %w: %s", cmd, err, message)
}

func run(ctx context.Context, name string, args ...string) error {
	ctx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	out, err := exec.CommandContext(ctx, name, args...).CombinedOutput()
	// Some macOS route errors are printed even if the process exits zero.
	if name == "route" && bytes.Contains(out, []byte("File exists")) {
		return ErrRouteConflict
	}
	if err != nil || (name == "route" && bytes.Contains(out, []byte("writing to routing socket"))) {
		return commandError(name+" "+strings.Join(args, " "), out, err)
	}
	return nil
}

func netmask(bits int) string {
	return net.IP(net.CIDRMask(bits, 32)).String()
}

func changeRoute(ctx context.Context, action string, p netip.Prefix, name string) error {
	kind, target := "-net", p.String()
	if p.Bits() == 32 {
		kind, target = "-host", p.Addr().String()
	}
	return run(ctx, "route", "-n", action, kind, target, "-interface", name)
}

func applyPlatform(dev Device, s Settings, routes []netip.Prefix, changes <-chan struct{}) (Undo, error) {
	u, ok := dev.(*utun)
	if !ok {
		return nil, errors.New("unexpected device type")
	}
	var actions rollback
	ctx := context.Background()
	name := u.Name()
	ip := s.Address.Addr().String()
	args := []string{name, "inet", ip, ip, "netmask", netmask(s.Address.Bits())}
	if s.MTU >= 576 {
		args = append(args, "mtu", fmt.Sprint(s.MTU))
	}
	if err := run(ctx, "ifconfig", append(args, "up")...); err != nil {
		return nil, err
	}
	actions = append(actions, func() error { return run(ctx, "ifconfig", name, "inet", ip, "-alias") })
	u.setIPv4(s.Address, s.Gateway)

	// utun is point-to-point; unlike Wintun it needs an explicit subnet route.
	routes = append([]netip.Prefix{s.Address.Masked()}, routes...)
	installed := 0
	actions = append(actions, func() error {
		table, err := u.routes()
		if err != nil {
			return err
		}
		var errs []error
		for i := installed - 1; i >= 0; i-- {
			if p := routes[i]; table[p] {
				errs = append(errs, changeRoute(ctx, "delete", p, name))
			}
		}
		return errors.Join(errs...)
	})
	for _, p := range routes {
		if err := changeRoute(ctx, "add", p, name); err != nil {
			return actions.fail(err)
		}
		installed++
	}
	if len(s.DNSDomains) > 0 {
		key := dnsKeyPrefix + name + "/DNS"
		if err := setDNS(ctx, key, s.DNS, s.DNSDomains); err != nil {
			return actions.fail(fmt.Errorf("DNS: %w", err))
		}
		actions = append(actions, func() error {
			err := scutil(ctx, "remove "+key+"\n")
			if err != nil {
				// A path change may already have removed the resolver.
				if missing, _ := resolverMissing(ctx, key); missing {
					return nil
				}
			}
			return err
		})
	}
	if changes != nil {
		// Last in, first out: drain repairs before removing any settings.
		actions = append(actions, watchNetwork(changes, func(ctx context.Context) error {
			return u.repair(ctx, s, routes)
		}))
	}
	return actions.run, nil
}

// Only domains validated by splitRoutes are passed to scutil.
func setDNS(ctx context.Context, key string, servers []netip.Addr, domains []string) error {
	if len(domains) == 0 {
		return errors.New("内网域名不能为空")
	}
	var b strings.Builder
	b.WriteString("d.init\nd.add ServerAddresses *")
	for _, s := range servers {
		b.WriteString(" " + s.String())
	}
	b.WriteString("\nd.add SupplementalMatchDomains * " + strings.Join(domains, " ") + "\nset " + key + "\n")
	return scutil(ctx, b.String())
}

func scutil(ctx context.Context, script string) error {
	ctx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, "scutil")
	cmd.Stdin = strings.NewReader(script)
	out, err := cmd.CombinedOutput()
	if err != nil || len(bytes.TrimSpace(out)) > 0 {
		return commandError("scutil", out, err)
	}
	return nil
}

const dnsKeyPrefix = "State:/Network/Service/lanbridge-"

// A crashed helper can leave a resolver behind. Never remove a resolver for a
// live adapter, including one owned by a different logged-in user.
var ownedResolver = regexp.MustCompile(`^` + regexp.QuoteMeta(dnsKeyPrefix) + `(utun[0-9]+)/DNS$`)

func CleanupStale(ctx context.Context) error {
	ctx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, "scutil")
	cmd.Stdin = strings.NewReader("list State:/Network/Service/lanbridge-.*\n")
	out, err := cmd.Output()
	if err != nil {
		return err
	}
	scanner := bufio.NewScanner(bytes.NewReader(out))
	for scanner.Scan() {
		_, key, ok := strings.Cut(scanner.Text(), "= ")
		match := ownedResolver.FindStringSubmatch(key)
		if !ok || match == nil {
			continue
		}
		interfaces, err := net.Interfaces()
		if err != nil {
			return err
		}
		live := false
		for _, iface := range interfaces {
			if iface.Name == match[1] {
				live = true
				break
			}
		}
		if !live {
			if err := scutil(ctx, "remove "+key+"\n"); err != nil {
				return err
			}
		}
	}
	return scanner.Err()
}

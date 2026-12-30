package nic

import (
	"context"
	"errors"
	"net/netip"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"testing/synctest"
	"time"

	"github.com/mikuta0407/secon/internal/l2"
)

func TestScopedIntranet(t *testing.T) {
	for _, scenario := range []string{"scoped", "no-domain", "dns-error", "public-prefix", "bad-lease", "conflict", "no-gateway"} {
		t.Run(scenario, func(t *testing.T) {
			root := t.TempDir()
			t.Setenv("PATH", root)
			t.Setenv("LOG", filepath.Join(root, "log"))
			t.Setenv("MODE", scenario)
			for _, cmd := range []string{"route", "ifconfig", "scutil"} {
				err := os.WriteFile(filepath.Join(root, cmd), []byte(`#!/bin/sh
printf '%s %s\n' "${0##*/}" "$*" >>"$LOG"
if [ "${0##*/}" = scutil ]; then
 /bin/cat >>"$LOG"
 if [ "$MODE" = dns-error ]; then echo 'DNS failed';exit 1;fi
fi
`), 0700)
				if err != nil {
					t.Fatal(err)
				}
			}
			dev := &utun{name: "utun42", emu: l2.NewEmulator([]byte{2, 1, 2, 3, 4, 5})}
			s := Settings{
				Address: netip.MustParsePrefix("172.20.2.7/24"), Gateway: netip.MustParseAddr("172.20.2.1"),
				Routes:     []netip.Prefix{netip.MustParsePrefix("10.0.0.0/8"), netip.MustParsePrefix("172.20.2.0/24")},
				DNS:        []netip.Addr{netip.MustParseAddr("10.0.1.53"), netip.MustParseAddr("172.22.1.53")},
				DNSDomains: []string{"corp.example"},
			}
			switch scenario {
			case "no-domain":
				s.DNSDomains = nil
			case "public-prefix":
				s.Routes[0] = netip.MustParsePrefix("0.0.0.0/0")
			case "no-gateway":
				s.Gateway = netip.Addr{}
			case "conflict":
				s.Peer = netip.MustParseAddr("172.22.1.53")
			case "bad-lease":
				s.Address = netip.MustParsePrefix("172.20.2.7/1")
			}
			dev.routes = func() (routeTable, error) {
				return routeTable{s.Address.Masked(): true, s.Routes[0]: true, netip.MustParsePrefix("172.22.1.53/32"): true}, nil
			}
			undo, err := Apply(dev, s, nil)
			ok := scenario == "scoped" || scenario == "no-domain"
			if (err == nil) != ok {
				t.Fatalf("unexpected result: %v", err)
			}
			if ok {
				undo()
			}
			data, readErr := os.ReadFile(os.Getenv("LOG"))
			if !ok && scenario != "dns-error" {
				if !os.IsNotExist(readErr) {
					t.Fatalf("invalid plan changed the system: %s", data)
				}
				return
			}
			if readErr != nil {
				t.Fatal(readErr)
			}
			log := string(data)
			for _, forbidden := range []string{"inet6", "0.0.0.0/0", "0.0.0.0/1", "128.0.0.0/1", "SearchOrder", `MatchDomains * ""`, "-host 10.0.1.53"} {
				if strings.Contains(log, forbidden) {
					t.Fatal(log)
				}
			}
			if strings.Count(log, "route -n add ") != strings.Count(log, "route -n delete ") || !strings.HasSuffix(log, "ifconfig utun42 inet 172.20.2.7 -alias\n") {
				t.Fatal(log)
			}
			if strings.Count(log, "add -net 172.20.2.0/24") != 1 || !strings.Contains(log, "add -net 10.0.0.0/8 -interface utun42") {
				t.Fatal(log)
			}
			if scenario == "no-domain" {
				if strings.Contains(log, "scutil") || strings.Contains(log, "-host") {
					t.Fatal(log)
				}
			} else if !strings.Contains(log, "d.add SupplementalMatchDomains * corp.example\n") || !strings.Contains(log, "add -host 172.22.1.53 -interface utun42") || ok && !strings.Contains(log, "remove "+dnsKeyPrefix+"utun42/DNS") {
				t.Fatal(log)
			}
		})
	}
}

func TestNetworkChangeRepairsOnlyMissingSettings(t *testing.T) {
	root := t.TempDir()
	t.Setenv("PATH", root)
	log := filepath.Join(root, "log")
	t.Setenv("LOG", log)
	for _, cmd := range []string{"route", "ifconfig", "scutil"} {
		if err := os.WriteFile(filepath.Join(root, cmd), []byte(`#!/bin/sh
if [ "${0##*/}" = scutil ]; then
 read action key
 if [ "$action" = list ]; then
   if [ -e "$LOG.dns" ]; then echo '  subKey [0] = State:/Network/Service/lanbridge-utun42/DNS'
   else echo '  no keys.'; fi
   exit 0
 fi
 echo "$action $key" >>"$LOG"
 /bin/cat >>"$LOG"
 : > "$LOG.dns"
else
 echo "${0##*/} $*" >>"$LOG"
fi
`), 0700); err != nil {
			t.Fatal(err)
		}
	}
	changes := make(chan struct{}, 1)
	s := Settings{
		Address: netip.MustParsePrefix("172.20.2.7/24"), Gateway: netip.MustParseAddr("172.20.2.1"),
		Routes: []netip.Prefix{netip.MustParsePrefix("10.8.0.0/16")},
		DNS:    []netip.Addr{netip.MustParseAddr("172.22.1.53")}, DNSDomains: []string{"corp.example"},
	}
	host := netip.MustParsePrefix("172.22.1.53/32")
	dev := &utun{name: "utun42", emu: l2.NewEmulator([]byte{2, 1, 2, 3, 4, 5})}
	dev.routes = func() (routeTable, error) {
		table := routeTable{s.Address.Masked(): true, s.Routes[0]: false} // now on another interface
		if _, err := os.Stat(log + ".dns"); err == nil {
			table[host] = true
		}
		return table, nil
	}
	undo, err := Apply(dev, s, changes)
	if err != nil {
		t.Fatal(err)
	}
	defer func() {
		if undo != nil {
			undo()
		}
	}()
	if err := os.Truncate(log, 0); err != nil {
		t.Fatal(err)
	}
	if err := dev.repair(t.Context(), s, []netip.Prefix{s.Address.Masked(), s.Routes[0], host}); err != nil {
		t.Fatal(err)
	}
	if data, err := os.ReadFile(log); err != nil || len(data) != 0 {
		t.Fatal("an intact configuration was rewritten", string(data), err)
	}
	if err := os.Remove(log + ".dns"); err != nil {
		t.Fatal(err)
	}
	if err := os.Truncate(log, 0); err != nil {
		t.Fatal(err)
	}
	changes <- struct{}{}
	deadline := time.Now().Add(4 * time.Second)
	for {
		if _, err := os.Stat(log + ".dns"); err == nil {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("DNS was not restored")
		}
		time.Sleep(20 * time.Millisecond)
	}
	changes <- struct{}{} // pending while disconnecting
	err = undo()
	undo = nil
	if err != nil {
		t.Fatal(err)
	}
	data, err := os.ReadFile(log)
	got := string(data)
	if err != nil || strings.Count(got, "route -n add") != 1 ||
		!strings.Contains(got, "add -host 172.22.1.53 -interface utun42") || strings.Contains(got, "10.8.0.0") ||
		strings.Count(got, "set "+dnsKeyPrefix+"utun42/DNS") != 1 || !strings.Contains(got, "SupplementalMatchDomains * corp.example") ||
		!strings.Contains(got, "remove "+dnsKeyPrefix+"utun42/DNS") || !strings.HasSuffix(got, "-alias\n") {
		t.Fatal(got, err)
	}
}

func TestPathNotificationsBoundedAndStoppedBeforeUndo(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		changes := make(chan struct{}, 8)
		calls := 0
		drained := false
		stop := watchNetwork(changes, func(ctx context.Context) error {
			calls++
			if calls <= 2 {
				return errors.New("system configuration temporarily unavailable")
			}
			<-ctx.Done()
			drained = true
			return ctx.Err()
		})
		for range cap(changes) {
			changes <- struct{}{}
		}
		time.Sleep(time.Minute)
		synctest.Wait()
		if calls != 2 {
			t.Fatal("expected a coalesced check and one retry", calls)
		}
		changes <- struct{}{}
		time.Sleep(2 * time.Second)
		stop()
		changes <- struct{}{}
		time.Sleep(time.Minute)
		if !drained || calls != 3 {
			t.Fatal("repair overlapped teardown or restarted", drained, calls)
		}
	})
}

func TestCleanOnlyOrphanedResolvers(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("PATH", dir)
	log := filepath.Join(dir, "log")
	t.Setenv("LOG", log)
	script := `#!/bin/sh
read action key
if [ "$action" = list ];then
  echo '  subKey [0] = State:/Network/Service/lanbridge-utun99999999/DNS'
  echo '  subKey [1] = State:/Network/Service/lanbridge-other/DNS'
  echo '  subKey [2] = State:/Network/Service/lanbridge-utun123/IPv4'
  echo '  subKey [3] = State:/Network/Service/unrelated/DNS'
else
  echo "$action $key" >>"$LOG"
fi
`
	if err := os.WriteFile(filepath.Join(dir, "scutil"), []byte(script), 0700); err != nil {
		t.Fatal(err)
	}
	if err := CleanupStale(context.Background()); err != nil {
		t.Fatal(err)
	}
	b, err := os.ReadFile(log)
	if err != nil || string(b) != "remove State:/Network/Service/lanbridge-utun99999999/DNS\n" {
		t.Fatal(string(b), err)
	}
}

package engine

import (
	"context"
	"errors"
	"io"
	"net/netip"
	"slices"
	"sync"
	"testing"
	"testing/synctest"
	"time"
)

var testGateway = netip.MustParseAddr("192.168.20.1")

func TestGatewayOutageAndRecovery(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		ctx, cancel := context.WithCancel(t.Context())
		defer cancel()
		var c client
		var transitions []string
		events := Events{
			Connected:    func(link Link) error { transitions = append(transitions, link.Address); return nil },
			Reconnecting: func() error { transitions = append(transitions, "retry"); return nil },
		}
		attempts := 0
		err := supervise(ctx, events, func(ctx context.Context, ready func(Link) error) error {
			attempts++
			ctx, stop := context.WithCancelCause(ctx)
			var wg sync.WaitGroup
			defer func() {
				stop(nil)
				wg.Wait()
				transitions = append(transitions, "clean")
			}()
			round := 0
			start := time.Now()
			if attempts == 2 {
				// The transport can drop again before the gateway is confirmed.
				time.AfterFunc(time.Second, func() { stop(io.EOF) })
			}
			probe := func() (<-chan struct{}, <-chan struct{}) {
				round++
				echo, traffic := make(chan struct{}), make(chan struct{})
				switch attempts {
				case 1:
					// Learn that ping works, then tolerate three misses, real
					// traffic and another three misses before a good echo.
					switch round {
					case 1, 2, 10:
						close(echo)
					case 6:
						close(traffic)
					}
				case 4:
					if round == 2 {
						close(echo)
					}
				}
				return echo, traffic
			}
			if err := c.watchGateway(ctx, stop, &wg, testGateway, probe); err != nil {
				return err
			}
			switch attempts {
			case 1:
				if err := ready(Link{Address: "up"}); err != nil {
					return err
				}
				<-ctx.Done()
				if elapsed := time.Since(start); elapsed != 70*time.Second {
					t.Fatalf("outage detected after %v", elapsed)
				}
				return context.Cause(ctx)
			case 4:
				if time.Since(start) != 5*time.Second {
					t.Fatal("reported connected before the first successful reply")
				}
				if err := ready(Link{Address: "back"}); err != nil {
					return err
				}
				cancel()
				return nil
			default:
				t.Fatal("dead tunnel reported as connected")
				return nil
			}
		})
		if err != nil || !slices.Equal(transitions, []string{"up", "clean", "retry", "clean", "clean", "back", "clean"}) {
			t.Fatal(transitions, err)
		}
	})
}

func TestGatewayRecoverySharesDeadline(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		var c client
		start := time.Now()
		connections, retries := 0, 0
		events := Events{
			Connected:    func(Link) error { connections++; return nil },
			Reconnecting: func() error { retries++; return nil },
		}
		err := supervise(t.Context(), events, func(ctx context.Context, ready func(Link) error) error {
			if connections == 0 {
				if err := ready(Link{}); err != nil {
					return err
				}
				c.failedGateway = testGateway
				return errGatewayUnreachable
			}
			ctx, stop := context.WithCancelCause(ctx)
			var wg sync.WaitGroup
			defer wg.Wait()
			defer stop(nil)
			return c.watchGateway(ctx, stop, &wg, testGateway, func() (<-chan struct{}, <-chan struct{}) {
				return make(chan struct{}), make(chan struct{})
			})
		})
		if !errors.Is(err, errTimeout) || time.Since(start) != connectionTimeout || connections != 1 || retries != 1 {
			t.Fatal(err, time.Since(start), connections, retries)
		}
	})
}

func TestGatewayNoPingOrManualStop(t *testing.T) {
	for _, scenario := range []string{"no-gateway", "blocked", "cancel-recovery"} {
		t.Run(scenario, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				ctx, stop := context.WithCancelCause(t.Context())
				defer stop(nil)
				var wg sync.WaitGroup
				var c client
				gw := testGateway
				if scenario == "no-gateway" {
					gw = netip.Addr{}
				}
				if scenario == "cancel-recovery" {
					c.failedGateway = gw
					time.AfterFunc(time.Second, func() { stop(context.Canceled) })
				}
				err := c.watchGateway(ctx, stop, &wg, gw, func() (<-chan struct{}, <-chan struct{}) {
					if !gw.IsValid() {
						t.Error("probed a missing gateway")
					}
					return make(chan struct{}), make(chan struct{})
				})
				if scenario == "cancel-recovery" {
					if !errors.Is(err, context.Canceled) {
						t.Fatal("stop during recovery", err)
					}
				} else {
					time.Sleep(2 * time.Minute)
					if err != nil || ctx.Err() != nil {
						t.Fatal("unconfirmed gateway disconnected", err, context.Cause(ctx))
					}
				}
				stop(nil)
				wg.Wait()
			})
		})
	}
}

package engine

import (
	"context"
	"errors"
	"io"
	"slices"
	"testing"
	"testing/synctest"
	"time"
)

func TestGatewaySilenceDoesNotCloseLiveSession(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		start := time.Now()
		ctx, cancel := context.WithCancel(t.Context())
		defer cancel()
		var transitions []bool
		var refreshes []int
		round := 0
		probe := func(refresh bool) (<-chan struct{}, <-chan struct{}) {
			round++
			if refresh {
				refreshes = append(refreshes, round)
			}
			echo, traffic := make(chan struct{}), make(chan struct{})
			switch round {
			case 1, 2, 3, 17:
				close(echo)
			case 12:
				close(traffic)
			case 18:
				cancel()
			}
			return echo, traffic
		}
		err := monitorGateway(ctx, probe, func(ok bool) error {
			if len(transitions) == 0 && time.Since(start) != 35*time.Second {
				t.Fatal("unexpected first warning at", time.Since(start))
			}
			transitions = append(transitions, ok)
			return nil
		})
		if err != nil || round != 18 || !slices.Equal(transitions, []bool{false, true, false, true}) {
			t.Fatal("gateway status should change once per outage and recovery", round, transitions, err)
		}
		if !slices.Equal(refreshes, []int{5, 11, 14}) {
			t.Fatal("expected rate-limited ARP refresh during each outage", refreshes)
		}
	})
}

func TestGatewayIgnoresBlockedPingAndBriefLoss(t *testing.T) {
	for _, scenario := range []string{"no-gateway", "blocked", "intermittent", "active"} {
		t.Run(scenario, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				ctx, cancel := context.WithTimeout(t.Context(), 2*time.Minute)
				defer cancel()
				round := 0
				err := monitorGateway(ctx, func(refresh bool) (<-chan struct{}, <-chan struct{}) {
					round++
					if scenario == "no-gateway" {
						return nil, nil
					}
					echo, traffic := make(chan struct{}), make(chan struct{})
					if scenario == "intermittent" && round%6 == 1 || scenario == "active" && round <= 2 {
						close(echo)
					}
					if scenario == "active" && round%4 == 2 {
						close(traffic)
					}
					if refresh && scenario != "active" {
						t.Fatal("tried to repair a gateway with unconfirmed ping support")
					}
					return echo, traffic
				}, func(bool) error { return errors.New("unexpected gateway warning") })
				if err != nil || scenario != "no-gateway" && ctx.Err() == nil {
					t.Fatal("monitor ended unexpectedly", err, round)
				}
			})
		})
	}
}

func TestTransportLossWhileGatewaySilent(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		ctx, cancel := context.WithCancel(t.Context())
		defer cancel()
		var events []string
		err := supervise(ctx, Events{
			Connected:    func(Link) error { events = append(events, "up"); return nil },
			Reconnecting: func() error { events = append(events, "retry"); return nil },
		}, func(ctx context.Context, ready func(Link) error) error {
			if err := ready(Link{}); err != nil {
				return err
			}
			if len(events) > 1 {
				cancel()
				return nil
			}
			ctx, stop := context.WithCancelCause(ctx)
			time.AfterFunc(time.Minute, func() { stop(io.EOF) })
			start := time.Now()
			err := monitorGateway(ctx, func(bool) (<-chan struct{}, <-chan struct{}) {
				echo := make(chan struct{})
				if time.Since(start) < 15*time.Second {
					close(echo)
				}
				return echo, nil
			}, func(bool) error { events = append(events, "warning"); return nil })
			if err != nil || !errors.Is(context.Cause(ctx), io.EOF) {
				t.Fatal("session ended before real transport failure", err)
			}
			return context.Cause(ctx)
		})
		if err != nil || !slices.Equal(events, []string{"up", "warning", "retry", "up"}) {
			t.Fatal(events, err)
		}
	})
}

package engine

import (
	"context"
	"net/netip"
	"sync"
	"time"
)

const (
	probeInterval = 5 * time.Second
	missedProbes  = 4
)

type gatewayProbe func() (echo, traffic <-chan struct{})

// Only an outage of a previously responsive gateway gates the next CONNECTED.
// The session's cancellation and retry deadline also cover this wait.
func (c *client) watchGateway(ctx context.Context, stop context.CancelCauseFunc, wg *sync.WaitGroup, gateway netip.Addr, probe gatewayProbe) error {
	if !gateway.Is4() || ctx.Err() != nil {
		return context.Cause(ctx)
	}
	var healthy chan struct{}
	var recovered func()
	if gateway == c.failedGateway {
		healthy = make(chan struct{})
		recovered = func() {
			c.failedGateway = netip.Addr{}
			close(healthy)
		}
	} else {
		c.failedGateway = netip.Addr{}
	}
	wg.Go(func() {
		if err := monitorGateway(ctx, probe, recovered); err != nil {
			c.failedGateway = gateway
			stop(err)
		}
	})
	if healthy != nil {
		select {
		case <-ctx.Done():
			return context.Cause(ctx)
		case <-healthy:
		}
	}
	return nil
}

func monitorGateway(ctx context.Context, probe gatewayProbe, recovered func()) error {
	armed := recovered != nil
	hits, misses := 0, 0
	for ctx.Err() == nil {
		echo, traffic := probe()
		if echo == nil && traffic == nil {
			if recovered != nil {
				return errGatewayUnreachable
			}
			return nil
		}
		timer := time.NewTimer(probeInterval)
		replied, active := false, false
	round:
		for {
			select {
			case <-ctx.Done():
				timer.Stop()
				return nil
			case <-echo:
				echo = nil
				replied = true
			case <-traffic:
				traffic = nil
				active = true
			case <-timer.C:
				break round
			}
			if recovered != nil {
				recovered()
				recovered = nil
			}
		}
		// A network that blocks ping must never be disconnected for it.
		if replied {
			hits++
			armed = armed || hits >= 2
		} else {
			hits = 0
		}
		if !armed || replied || active {
			misses = 0
			continue
		}
		misses++
		if misses >= missedProbes {
			return errGatewayUnreachable
		}
	}
	return nil
}

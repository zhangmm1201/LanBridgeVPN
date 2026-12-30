package engine

import (
	"context"
	"time"
)

const (
	probeInterval = 5 * time.Second
	missedProbes  = 4
)

type gatewayProbe func(refreshARP bool) (echo, traffic <-chan struct{})

// Gateway silence is an intranet warning, never a VPN transport failure. Only
// the session reader can tell whether the server is still sending keepalives.
func monitorGateway(ctx context.Context, probe gatewayProbe, report func(bool) error) error {
	armed, warned := false, false
	hits, misses := 0, 0
	for ctx.Err() == nil {
		// Re-resolve the next hop after the first miss, then every 30s while
		// silent. Keep using the cached address until a new one is learned.
		echo, traffic := probe(misses%6 == 1)
		if echo == nil && traffic == nil {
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
			if warned {
				if err := report(true); err != nil {
					timer.Stop()
					return err
				}
				warned = false
			}
		}
		// Do not warn on networks that never supported ping.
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
		if misses == missedProbes && report != nil {
			if err := report(false); err != nil {
				return err
			}
			warned = true
		}
	}
	return nil
}

package engine

import (
	"context"
	"errors"
	"io"
	"slices"
	"testing"
	"testing/synctest"
	"time"

	"github.com/mikuta0407/secon/internal/proto"
	"github.com/mikuta0407/secon/internal/transport"
)

func TestReconnectAfterCleanup(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		ctx, cancel := context.WithCancel(t.Context())
		defer cancel()
		var log []string
		events := Events{
			Connected:    func(link Link) error { log = append(log, link.Address); return nil },
			Reconnecting: func() error { log = append(log, "retry"); return nil },
		}
		count := 0
		err := supervise(ctx, events, func(ctx context.Context, ready func(Link) error) error {
			count++
			defer func() { log = append(log, "clean") }()
			switch count {
			case 1:
				if err := ready(Link{Address: "a"}); err != nil {
					return err
				}
				time.Sleep(time.Hour) // No timeout while connected.
				if ctx.Err() != nil {
					t.Fatal("online session expired")
				}
				return io.EOF
			case 2:
				return io.ErrUnexpectedEOF
			case 3:
				if err := ready(Link{Address: "b"}); err != nil {
					return err
				}
				cancel()
				return io.EOF
			default:
				t.Fatal("retried manual stop")
				return nil
			}
		})
		if err != nil || !slices.Equal(log, []string{"a", "clean", "retry", "clean", "b", "clean"}) {
			t.Fatalf("unexpected transitions: %v %v", log, err)
		}
	})
}

func TestTerminalErrorsAndStop(t *testing.T) {
	for _, fatal := range []error{&proto.ServerError{Code: 9}, &proto.ServerError{Code: 8}, transport.ErrPinMismatch, errors.New("bad gateway"), &CleanupError{io.EOF}} {
		calls := 0
		err := supervise(t.Context(), Events{Connected: func(Link) error { return nil }, Reconnecting: func() error { t.Fatal("retried permanent error"); return nil }}, func(ctx context.Context, ready func(Link) error) error {
			calls++
			if err := ready(Link{}); err != nil {
				return err
			}
			return fatal
		})
		if calls != 1 || !errors.Is(err, fatal) {
			t.Fatal("terminal error hidden", err)
		}
	}
	ctx, cancel := context.WithCancel(t.Context())
	defer cancel()
	calls := 0
	err := supervise(ctx, Events{Connected: func(Link) error { return nil }, Reconnecting: func() error { cancel(); return nil }}, func(ctx context.Context, ready func(Link) error) error {
		calls++
		if err := ready(Link{}); err != nil {
			return err
		}
		return io.EOF
	})
	if calls != 1 || err != nil {
		t.Fatal("stop during backoff", calls, err)
	}
	if err := supervise(t.Context(), Events{}, func(context.Context, func(Link) error) error { return io.EOF }); !errors.Is(err, io.EOF) {
		t.Fatal("initial failure retried")
	}
}

func TestOutageHasOneDeadline(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		start := time.Now()
		calls := 0
		events := Events{Connected: func(Link) error { return nil }, Reconnecting: func() error { return nil }}
		err := supervise(t.Context(), events, func(ctx context.Context, ready func(Link) error) error {
			calls++
			if calls == 1 {
				if err := ready(Link{}); err != nil {
					return err
				}
				return io.EOF
			}
			if calls <= 3 {
				return io.EOF
			}
			<-ctx.Done()
			return ctx.Err()
		})
		if !errors.Is(err, errTimeout) || time.Since(start) != connectionTimeout || calls != 4 {
			t.Fatal(err, time.Since(start), calls)
		}
	})
}

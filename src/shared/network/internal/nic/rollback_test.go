package nic

import (
	"errors"
	"testing"
)

func TestRollbackContinuesAfterError(t *testing.T) {
	order := ""
	cleanup := errors.New("remove DNS")
	cause := errors.New("apply failed")
	actions := rollback{
		func() error { order += "ip"; return nil },
		func() error { order += "route "; return nil },
		func() error { order += "dns "; return cleanup },
	}
	_, err := actions.fail(cause)
	if order != "dns route ip" || !errors.Is(err, cleanup) || !errors.Is(err, cause) {
		t.Fatalf("partial rollback %q, %v", order, err)
	}
}

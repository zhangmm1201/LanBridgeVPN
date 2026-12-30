package main

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"os/exec"
	"strings"
	"testing"
	"testing/synctest"
	"time"

	"github.com/mikuta0407/secon/internal/engine"
	"golang.org/x/sys/unix"
)

const macRequest = `{"server":"example.org:443","hub":"Office","user":"test","password":"first","dns":[],"intranet_networks":[],"intranet_domains":[]}`

// Run the production startup path in a child, never change the test runner's group.
func TestMacAgentProcessGroup(t *testing.T) {
	if os.Getenv("LANBRIDGE_TEST_AGENT_GROUP") != "1" {
		cmd := exec.CommandContext(t.Context(), os.Args[0], "-test.run=^TestMacAgentProcessGroup$")
		cmd.Env = append(os.Environ(), "LANBRIDGE_TEST_AGENT_GROUP=1")
		if out, err := cmd.CombinedOutput(); err != nil {
			t.Fatalf("agent: %v\n%s", err, out)
		}
		return
	}
	inherited := unix.Getpgrp()
	// No request, just EOF: startup must also work when already a group leader.
	for range 2 {
		client, agent := net.Pipe()
		client.Close()
		err := runAuthorizedAgent(t.Context(), agent)
		agent.Close()
		if err != nil {
			t.Fatal(err)
		}
		if group := unix.Getpgrp(); group == inherited || group != os.Getpid() {
			t.Fatalf("agent pid %d still in launcher group %d", os.Getpid(), group)
		}
	}
}

func TestMacAgentControlLoss(t *testing.T) {
	const reported = "ERROR {\"code\":\"connection\",\"message\":\"test\"}\n"
	for _, tc := range []struct {
		name   string
		cancel bool
		event  string
	}{
		{"agent vanished", false, ""},
		{"client closed", true, ""},
		{"reported failure", false, reported},
	} {
		t.Run(tc.name, func(t *testing.T) {
			client, agent := net.Pipe()
			defer client.Close()
			ctx, cancel := context.WithCancel(t.Context())
			defer cancel()
			if tc.cancel {
				cancel()
			}
			go func() {
				defer agent.Close()
				fmt.Fprint(agent, "CONNECTED {}\n", tc.event)
			}()
			var out strings.Builder
			if err := relayMacEvents(ctx, client, &out); err != nil {
				t.Fatal(err)
			}
			got := strings.TrimPrefix(out.String(), "CONNECTED {}\n")
			if tc.cancel || tc.event != "" {
				if got != tc.event {
					t.Fatalf("unexpected extra failure: %q", got)
				}
			} else if !strings.HasPrefix(got, "ERROR ") || !strings.Contains(got, "网络助手") {
				t.Fatalf("missing local control failure: %q", got)
			}
		})
	}
}

func TestMacHelperReconnect(t *testing.T) {
	for name, changed := range map[string]string{
		"hub": strings.Replace(macRequest, "Office", "Other", 1),
		"dns": strings.Replace(macRequest, `"dns":[]`, `"dns":["10.0.0.53"]`, 1),
	} {
		t.Run(name, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) { testMacHelperReconnect(t, changed) })
		})
	}
}

func testMacHelperReconnect(t *testing.T, changed string) {
	client, agent := net.Pipe()
	defer client.Close()
	client.SetDeadline(time.Now().Add(5 * time.Second))
	done := make(chan error, 1)
	go func() {
		defer agent.Close()
		done <- serveMacAgent(t.Context(), agent, func(ctx context.Context, req connectRequest, out io.Writer, changes <-chan struct{}) error {
			if req.Password != "first" && req.Password != "second" {
				return errors.New("invalid credential")
			}
			fmt.Fprintln(out, "CONNECTED")
			select {
			case <-changes:
				fmt.Fprintln(out, "CHECKED")
			case <-ctx.Done():
				return errors.New("check interrupted the session")
			}
			<-ctx.Done()
			fmt.Fprintln(out, "CLEANED")
			return nil
		})
	}()
	// desktop re-encodes the first request, then forwards Swift's packets unchanged.
	first, err := readRequest(bufio.NewScanner(strings.NewReader(macRequest)))
	if err != nil {
		t.Fatal(err)
	}
	if err := json.NewEncoder(client).Encode(first); err != nil {
		t.Fatal(err)
	}
	events := bufio.NewScanner(client)
	read := func(want string) {
		t.Helper()
		if !events.Scan() || events.Text() != want {
			select {
			case err := <-done:
				t.Fatalf("expected %s, helper exited: %v", want, err)
			default:
			}
			t.Fatalf("expected %s, got %q (%v)", want, events.Text(), events.Err())
		}
	}
	read("CONNECTED")
	in, commands := io.Pipe()
	defer commands.Close()
	ready := make(chan net.Conn, 1)
	ready <- client
	go forwardMacCommands(t.Context(), bufio.NewScanner(in), ready)
	for i := 0; i < 2; i++ {
		if i == 1 {
			// Advance the fake clock with the app still open and the VPN disconnected.
			client.SetDeadline(time.Time{})
			time.Sleep(time.Hour)
			select {
			case err := <-done:
				t.Fatalf("helper exited while the original client was idle: %v", err)
			default:
			}
			client.SetDeadline(time.Now().Add(5 * time.Second))
			fmt.Fprintln(commands, strings.Replace(macRequest, "first", "second", 1))
			read("CONNECTED")
		}
		fmt.Fprintln(commands, "CHECK_NETWORK")
		read("CHECKED")
		for range 3 {
			fmt.Fprintln(commands, "CHECK_NETWORK")
		}
		fmt.Fprintln(commands, "STOP")
		read("CLEANED")
		read("STOPPED")
	}
	fmt.Fprintln(commands, changed)
	select {
	case err := <-done:
		if err == nil || !strings.Contains(err.Error(), "重新授权") {
			t.Fatalf("accepted a different network scope: %v", err)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("changed network scope did not end the helper")
	}
}

func TestMacHelperCannotReuseAfterEOFOrCleanupFailure(t *testing.T) {
	for _, scenario := range []string{"active", "idle", "cleanup failure"} {
		fail := scenario == "cleanup failure"
		client, agent := net.Pipe()
		client.SetDeadline(time.Now().Add(4 * time.Second))
		done := make(chan error, 1)
		go func() {
			defer agent.Close()
			done <- serveMacAgent(t.Context(), agent, func(ctx context.Context, _ connectRequest, _ io.Writer, _ <-chan struct{}) error {
				<-ctx.Done()
				if fail {
					return engine.NewCleanupError(errors.New("test cleanup"))
				}
				return nil
			})
		}()
		fmt.Fprintln(client, macRequest)
		if scenario != "active" {
			fmt.Fprintln(client, "STOP")
		}
		if scenario == "idle" {
			if line, err := bufio.NewReader(client).ReadString('\n'); err != nil || line != "STOPPED\n" {
				t.Fatalf("helper did not enter standby: %q %v", line, err)
			}
		}
		if !fail {
			client.Close()
		}
		select {
		case err := <-done:
			var cleanup *engine.CleanupError
			if errors.As(err, &cleanup) != fail || (!fail && err != nil) {
				t.Fatalf("unexpected cleanup result: %v", err)
			}
		case <-time.After(3 * time.Second):
			t.Fatalf("helper did not exit: %s", scenario)
		}
		client.Close()
	}
}

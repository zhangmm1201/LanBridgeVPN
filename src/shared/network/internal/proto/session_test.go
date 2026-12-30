package proto

import (
	"bufio"
	"errors"
	"io"
	"net"
	"os"
	"testing"
	"testing/synctest"
	"time"
)

// Keep the two directions independent. The peer sends heartbeats but never
// reads; this must not keep a blocked write alive.
func TestBlockedWriteWithLiveDownlink(t *testing.T) {
	for _, name := range []string{"data", "keepalive"} {
		t.Run(name, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				conn, peer := net.Pipe()
				defer peer.Close()
				defer conn.Close()
				s := &Session{conn: conn, r: bufio.NewReader(conn), Welcome: &Welcome{Timeout: 30 * time.Second}}
				read := make(chan error, 1)
				go func() { _, err := s.ReadFrame(make([]byte, MaxFrameSize)); read <- err }()
				wrote := make(chan error, 1)
				go func() {
					if name == "keepalive" {
						wrote <- s.sendKeepAlive()
					} else {
						wrote <- s.WriteFrames([]byte("frame"))
					}
				}()
				start := time.Now()
				ticker := time.NewTicker(10 * time.Second)
				defer ticker.Stop()
				for {
					select {
					case <-ticker.C:
						if time.Since(start) > s.Welcome.Timeout {
							t.Fatal("downlink heartbeats masked a stalled write")
						}
						if _, err := peer.Write([]byte{255, 255, 255, 255, 0, 0, 0, 1, 0}); err != nil {
							t.Fatal(err)
						}
					case err := <-read:
						t.Fatal("healthy downlink stopped", err)
					case err := <-wrote:
						if !errors.Is(err, os.ErrDeadlineExceeded) || time.Since(start) != s.Welcome.Timeout {
							t.Fatal("wrong write deadline", time.Since(start), err)
						}
						return
					}
				}
			})
		})
	}
}

func TestWriteAfterIdleAndShortStall(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		conn, peer := net.Pipe()
		defer peer.Close()
		defer conn.Close()
		s := &Session{conn: conn, Welcome: &Welcome{Timeout: 15 * time.Second}}
		for range 2 {
			go func() {
				time.Sleep(3 * time.Second)
				_, _ = io.ReadFull(peer, make([]byte, 11))
			}()
			if err := s.WriteFrames([]byte("abc")); err != nil {
				t.Fatal(err)
			}
			time.Sleep(time.Minute)
		}
	})
}

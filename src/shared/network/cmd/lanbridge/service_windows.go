package main

import (
	"bufio"
	"context"
	"encoding/binary"
	"errors"
	"fmt"
	"os"
	"time"
	"unicode/utf16"

	"github.com/mikuta0407/secon/internal/nic"
	"golang.org/x/sys/windows"
	"golang.org/x/sys/windows/svc"
)

const serviceName = "LanBridgeVPN"

func platformCommand(_ context.Context) bool {
	nsis := len(os.Args) == 4 && os.Args[3] == "--nsis"
	if (len(os.Args) == 3 || nsis) && os.Args[1] == "prepare-install" {
		if err := prepareInstall(os.Args[2]); err != nil {
			if nsis {
				// nsExec detects UTF-16LE; otherwise it decodes Go's UTF-8 as ANSI.
				_ = binary.Write(os.Stderr, binary.LittleEndian, utf16.Encode([]rune("\uFEFF"+err.Error())))
			} else {
				fmt.Fprintln(os.Stderr, err)
			}
			os.Exit(1)
		}
		return true
	}
	if len(os.Args) == 2 {
		switch os.Args[1] {
		case "install", "stop", "uninstall":
			if err := manageService(os.Args[1]); err != nil {
				fmt.Fprintln(os.Stderr, err)
				os.Exit(1)
			}
			return true
		}
	}
	if len(os.Args) != 2 || os.Args[1] != "service" {
		return false
	}
	if err := svc.Run(serviceName, windowsService{}); err != nil {
		os.Exit(1)
	}
	return true
}

type windowsService struct{}

func (windowsService) Execute(_ []string, requests <-chan svc.ChangeRequest, status chan<- svc.Status) (bool, uint32) {
	status <- svc.Status{State: svc.StartPending, WaitHint: 30000}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	pipe, err := createPipe(ctx)
	if err != nil {
		return true, 1
	}
	defer windows.CloseHandle(pipe.h)
	done := make(chan error, 1)
	go func() {
		// A crashed session can leave NRPT records. Never start a new tunnel
		// until the exact rules owned by the previous one are gone.
		stale := nic.CleanDNS()
		for ctx.Err() == nil {
			if err := pipe.accept(); err != nil {
				if errors.Is(err, windows.ERROR_NO_DATA) || errors.Is(err, windows.ERROR_BROKEN_PIPE) {
					windows.DisconnectNamedPipe(pipe.h)
					continue
				}
				done <- err
				return
			}
			if pipe.trustedClient() {
				if stale != nil {
					stale = nic.CleanDNS()
				}
				stale = serveClient(pipe, stale)
			}
			windows.DisconnectNamedPipe(pipe.h)
		}
		done <- nil
	}()
	running := svc.Status{State: svc.Running, Accepts: svc.AcceptStop | svc.AcceptShutdown}
	status <- running
	for {
		select {
		case cmd := <-requests:
			switch cmd.Cmd {
			case svc.Stop, svc.Shutdown:
				status <- svc.Status{State: svc.StopPending, WaitHint: 90000}
				cancel()
				<-done
				return false, 0
			case svc.Interrogate:
				status <- running
			}
		case <-done:
			return true, 2
		}
	}
}
func serveClient(p controlPipe, stale error) error {
	initial, cancel := context.WithTimeout(p.ctx, 15*time.Second)
	defer cancel()
	reader := &controlPipe{h: p.h, ctx: initial}
	sc := bufio.NewScanner(reader)
	req, err := readRequest(sc)
	cancel()
	if stale != nil {
		err = stale
	}
	if err == nil {
		run, stop := context.WithCancel(p.ctx)
		reader.ctx = run
		closed := make(chan struct{})
		// EOF, disconnect or any second line cancels only this owner's tunnel.
		go func() { sc.Scan(); stop(); close(closed) }()
		err = systemVPN(run, req, p, nil)
		stop()
		<-closed
		if nic.NeedsDNSCleanup() {
			stale = nic.CleanDNS()
			err = errors.Join(err, stale)
		}
	}
	if p.ctx.Err() != nil {
		return stale
	}
	if err != nil {
		writeFailure(p, err)
	} else {
		fmt.Fprintln(p, "STOPPED")
	}
	// Wait for peer EOF before DisconnectNamedPipe discards unread output.
	end, release := context.WithTimeout(p.ctx, 2*time.Second)
	defer release()
	p.ctx = end
	var ack [1]byte
	p.Read(ack[:])
	return stale
}

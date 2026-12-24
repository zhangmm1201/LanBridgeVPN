package main

import (
	"context"
	"errors"
	"io"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"time"
	"unsafe"

	"golang.org/x/sys/windows"
)

const pipeName = `\\.\pipe\LanBridgeVPN.v1`

type controlPipe struct {
	h   windows.Handle
	ctx context.Context
}

func createPipe(ctx context.Context) (controlPipe, error) {
	// One local instance, interactive logons only; the client also checks the SCM PID.
	sd, err := windows.SecurityDescriptorFromString("D:P(A;;GA;;;SY)(A;;GRGW;;;IU)")
	if err != nil {
		return controlPipe{}, err
	}
	sa := windows.SecurityAttributes{SecurityDescriptor: sd}
	sa.Length = uint32(unsafe.Sizeof(sa))
	name, _ := windows.UTF16PtrFromString(pipeName)
	h, err := windows.CreateNamedPipe(name, windows.PIPE_ACCESS_DUPLEX|windows.FILE_FLAG_OVERLAPPED|windows.FILE_FLAG_FIRST_PIPE_INSTANCE, windows.PIPE_REJECT_REMOTE_CLIENTS, 1, 65536, 65536, 0, &sa)
	return controlPipe{h, ctx}, err
}
func (p controlPipe) trustedClient() bool {
	var pid, session uint32
	if windows.GetNamedPipeClientProcessId(p.h, &pid) != nil || windows.ProcessIdToSessionId(pid, &session) != nil || session == 0 {
		return false
	}
	proc, err := windows.OpenProcess(windows.PROCESS_QUERY_LIMITED_INFORMATION, false, pid)
	if err != nil {
		return false
	}
	defer windows.CloseHandle(proc)
	exe, err := os.Executable()
	if err != nil {
		return false
	}
	buf := make([]uint16, 32768)
	n := uint32(len(buf))
	if windows.QueryFullProcessImageName(proc, 0, &buf[0], &n) != nil || !strings.EqualFold(windows.UTF16ToString(buf[:n]), filepath.Join(filepath.Dir(exe), "LanBridgeVPN.exe")) {
		return false
	}
	var owner, client windows.Token
	if windows.WTSQueryUserToken(session, &owner) != nil {
		return false
	}
	defer owner.Close()
	if windows.OpenProcessToken(proc, windows.TOKEN_QUERY, &client) != nil {
		return false
	}
	defer client.Close()
	a, err := owner.GetTokenUser()
	if err != nil {
		return false
	}
	b, err := client.GetTokenUser()
	return err == nil && windows.EqualSid(a.User.Sid, b.User.Sid)
}

// Give each overlapped operation its own event. Drain cancellation before
// returning so Windows never retains a pointer into a recycled Go buffer.
func (p controlPipe) transfer(start func(*windows.Overlapped, *uint32) error) (int, error) {
	ev, err := windows.CreateEvent(nil, 1, 0, nil)
	if err != nil {
		return 0, err
	}
	defer windows.CloseHandle(ev)
	op := windows.Overlapped{HEvent: ev}
	var n uint32
	err = start(&op, &n)
	if !errors.Is(err, windows.ERROR_IO_PENDING) {
		return int(n), err
	}
	done := make(chan struct{})
	stop := context.AfterFunc(p.ctx, func() { _ = windows.CancelIoEx(p.h, &op); close(done) })
	err = windows.GetOverlappedResult(p.h, &op, &n, true)
	if !stop() {
		<-done
	}
	return int(n), err
}
func (p controlPipe) accept() error {
	_, err := p.transfer(func(op *windows.Overlapped, _ *uint32) error { return windows.ConnectNamedPipe(p.h, op) })
	if errors.Is(err, windows.ERROR_PIPE_CONNECTED) {
		return nil
	}
	return err
}
func (p controlPipe) Read(b []byte) (int, error) {
	n, err := p.transfer(func(op *windows.Overlapped, n *uint32) error { return windows.ReadFile(p.h, b, n, op) })
	runtime.KeepAlive(b)
	return n, err
}
func (p controlPipe) Write(b []byte) (int, error) {
	ctx, cancel := context.WithTimeout(p.ctx, 4*time.Second)
	defer cancel()
	p.ctx = ctx
	n, err := p.transfer(func(op *windows.Overlapped, n *uint32) error { return windows.WriteFile(p.h, b, n, op) })
	runtime.KeepAlive(b)
	if n < len(b) && err == nil {
		err = io.ErrShortWrite
	}
	return n, err
}

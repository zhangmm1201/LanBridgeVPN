package main

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"reflect"
	"strconv"
	"strings"
	"time"

	"github.com/mikuta0407/secon/internal/config"
	"github.com/mikuta0407/secon/internal/engine"
	"github.com/mikuta0407/secon/internal/nic"
	"golang.org/x/sys/unix"
)

func platformCommand(ctx context.Context) bool {
	if len(os.Args) == 4 && os.Args[1] == "mac-agent" {
		if err := macAgent(ctx, os.Args[2], os.Args[3]); err != nil {
			fmt.Fprintln(os.Stderr, "连接失败:", err)
			os.Exit(1)
		}
		return true
	}
	if len(os.Args) != 2 || os.Args[1] != "desktop" {
		return false
	}
	sc := bufio.NewScanner(os.Stdin)
	req, err := readRequest(sc)
	clear(sc.Bytes())
	if err == nil {
		err = desktop(ctx, req, sc)
	}
	if err != nil {
		fmt.Fprintln(os.Stderr, "连接失败:", err)
		os.Exit(1)
	}
	return true
}

func peer(c *net.UnixConn, uid uint32) error {
	s, err := c.SyscallConn()
	if err != nil {
		return err
	}
	var cred *unix.Xucred
	var inner error
	if err = s.Control(func(fd uintptr) { cred, inner = unix.GetsockoptXucred(int(fd), unix.SOL_LOCAL, unix.LOCAL_PEERCRED) }); err != nil {
		return err
	}
	if inner != nil || cred == nil || cred.Uid != uid {
		return fmt.Errorf("无法确认本地连接身份")
	}
	return nil
}

func macAgent(ctx context.Context, path, owner string) error {
	uid, err := strconv.ParseUint(owner, 10, 32)
	if os.Geteuid() != 0 || err != nil || uid == 0 {
		return fmt.Errorf("需要本机授权")
	}
	os.Setenv("PATH", "/usr/bin:/bin:/usr/sbin:/sbin")
	c, err := net.DialUnix("unix", nil, &net.UnixAddr{Name: path, Net: "unix"})
	if err != nil {
		return err
	}
	defer c.Close()
	if err = peer(c, uint32(uid)); err != nil {
		return err
	}
	err = runAuthorizedAgent(ctx, c)
	if err != nil {
		writeFailure(c, err)
	}
	return err
}

func runAuthorizedAgent(ctx context.Context, c net.Conn) error {
	// launchd cleans up authtrampoline's process group on idle exit. Once
	// authenticated, the original control socket owns the agent's lifetime.
	if unix.Getpgrp() != os.Getpid() {
		if err := unix.Setpgid(0, 0); err != nil {
			return fmt.Errorf("无法为网络助手创建独立进程组：%w", err)
		}
	}
	stop := context.AfterFunc(ctx, func() { c.Close() })
	defer stop()
	return serveMacAgent(ctx, c, runMacVPN)
}

func runMacVPN(ctx context.Context, req connectRequest, out io.Writer, changes <-chan struct{}) error {
	if err := nic.CleanupStale(ctx); err != nil {
		if ctx.Err() != nil {
			return nil
		}
		return fmt.Errorf("未能检查上次连接的 DNS 设置：%w", err)
	}
	return systemVPN(ctx, req, out, changes)
}

// Only the original, already authenticated socket can request another connection.
// Keep the network scope, never the previous password, between sessions.
func serveMacAgent(ctx context.Context, c net.Conn, run func(context.Context, connectRequest, io.Writer, <-chan struct{}) error) error {
	sc := bufio.NewScanner(c)
	var allowed connectRequest
	// Bound startup only. After the first request the client's socket owns the lifetime.
	c.SetReadDeadline(time.Now().Add(15 * time.Second))
	for sc.Scan() && ctx.Err() == nil {
		req, err := config.Decode(sc.Bytes())
		clear(sc.Bytes())
		if err != nil {
			return err
		}
		scope := req
		scope.Password = ""
		// The first request omits empty DNS; Swift sends [] on reconnect.
		// Both select automatic DNS. Decode already normalizes networks and domains.
		if len(scope.DNS) == 0 {
			scope.DNS = nil
		}
		if allowed.Server == "" {
			allowed = scope
			c.SetReadDeadline(time.Time{})
		} else if !reflect.DeepEqual(allowed, scope) {
			return fmt.Errorf("连接设置已改变，请重新授权")
		}

		session, stop := context.WithCancel(ctx)
		stopped := make(chan bool, 1)
		changes := make(chan struct{}, 1)
		go func() {
			defer stop()
			for sc.Scan() {
				if sc.Text() != "CHECK_NETWORK" {
					stopped <- sc.Text() == "STOP"
					return
				}
				// A notification carries no settings and must never delay STOP.
				select {
				case changes <- struct{}{}:
				default:
				}
			}
			stopped <- false // EOF, including an app crash.
		}()
		err = run(session, req, c, changes)
		req.Password = ""
		stop()
		if err != nil || ctx.Err() != nil {
			return err
		}
		select {
		case requested := <-stopped:
			if !requested {
				return nil
			}
		default:
			return nil
		}
		// run has returned: route, DNS and interface teardown is complete.
		if _, err := fmt.Fprintln(c, "STOPPED"); err != nil {
			return err
		}
	}
	return nil
}

const launchScript = `on run vals
    set bin to quoted form of (item 1 of vals)
    set addr to quoted form of (item 2 of vals)
    set uid to quoted form of (item 3 of vals)
    do shell script (bin & " mac-agent " & addr & " " & uid & " </dev/null >/dev/null 2>&1 &") with prompt "岚桥 VPN 将设置内网路由和域名解析，断开后立即移除。岚桥运行期间，同一配置可复用本次授权，锁屏或休眠后需重新授权。" with administrator privileges
end run`

// Watch stdin even during authorization, so closing the app cancels the dialog.
// Subsequent commands can only go to the original verified agent.
func forwardMacCommands(ctx context.Context, sc *bufio.Scanner, ready <-chan net.Conn) {
	var c net.Conn
	for sc.Scan() {
		if c == nil {
			select {
			case c = <-ready:
			case <-ctx.Done():
				return
			}
		}
		line := sc.Bytes()
		if bytes.Equal(line, []byte("STOP")) {
			c.SetReadDeadline(time.Now().Add(8 * time.Second))
		}
		_, err := c.Write(append(line, '\n'))
		clear(line)
		if err != nil {
			return
		}
	}
}

func desktop(ctx context.Context, req connectRequest, sc *bufio.Scanner) error {
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	ready := make(chan net.Conn, 1)
	go func() {
		defer cancel()
		forwardMacCommands(ctx, sc, ready)
	}()
	exe, err := os.Executable()
	if err != nil {
		return err
	}
	dir, err := os.MkdirTemp("/private/tmp", "lanbridge-")
	if err != nil {
		return err
	}
	defer os.RemoveAll(dir)
	path := filepath.Join(dir, "control")
	l, err := net.ListenUnix("unix", &net.UnixAddr{Name: path, Net: "unix"})
	if err != nil {
		return err
	}
	defer l.Close()
	fmt.Println("AUTH")
	auth, done := context.WithTimeout(ctx, 120*time.Second)
	defer done()
	out, err := exec.CommandContext(auth, "/usr/bin/osascript", "-e", launchScript, exe, path, strconv.Itoa(os.Getuid())).CombinedOutput()
	if err != nil {
		if ctx.Err() != nil {
			return nil
		}
		if strings.Contains(string(out), "-128") {
			return fmt.Errorf("已取消授权")
		}
		if auth.Err() != nil {
			return fmt.Errorf("授权超时")
		}
		return fmt.Errorf("授权失败: %s", strings.TrimSpace(string(out)))
	}
	fmt.Println("STARTING")
	l.SetDeadline(time.Now().Add(12 * time.Second))
	c, err := l.AcceptUnix()
	if err != nil {
		return fmt.Errorf("系统服务未启动: %w", err)
	}
	defer c.Close()
	l.Close()
	if err = peer(c, 0); err != nil {
		return err
	}
	encoder := json.NewEncoder(c)
	encoder.SetEscapeHTML(false)
	if err = encoder.Encode(req); err != nil {
		return err
	}
	req.Password = ""
	ready <- c
	context.AfterFunc(ctx, func() {
		c.CloseWrite()
		c.SetReadDeadline(time.Now().Add(8 * time.Second))
	})
	return relayMacEvents(ctx, c, os.Stdout)
}

func relayMacEvents(ctx context.Context, c net.Conn, out io.Writer) error {
	events := bufio.NewScanner(c)
	for events.Scan() {
		line := events.Text()
		if line == "STOPPED" {
			if ctx.Err() != nil {
				return nil
			}
			c.SetReadDeadline(time.Time{})
		}
		if _, err := fmt.Fprintln(out, line); err != nil {
			return err
		}
		if strings.HasPrefix(line, "ERROR ") {
			return nil // Forward the structured error exactly once.
		}
	}
	if events.Err() != nil {
		// A timeout waiting for the privileged agent is not confirmation of cleanup.
		writeFailure(out, engine.NewCleanupError(events.Err()))
	} else if ctx.Err() == nil {
		// A live owner expects STOPPED or ERROR, never a silent EOF.
		writeFailure(out, engine.NewCleanupError(fmt.Errorf("与本机网络助手的连接意外中断，请重新连接。")))
	}
	return nil
}

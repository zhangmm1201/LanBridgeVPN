package main

import (
	"bufio"
	"context"
	"encoding/json"
	"fmt"
	"net"
	"os"
	"os/exec"
	"path/filepath"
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
	c.SetReadDeadline(time.Now().Add(15 * time.Second))
	sc := bufio.NewScanner(c)
	if !sc.Scan() {
		return fmt.Errorf("没有收到连接信息")
	}
	req, err := config.Decode(sc.Bytes())
	if err != nil {
		return err
	}
	c.SetReadDeadline(time.Time{})
	scope, stop := context.WithCancel(ctx)
	defer stop()
	go func() { sc.Scan(); stop() }()
	if err = nic.CleanupStale(scope); err != nil {
		if scope.Err() != nil {
			return nil
		}
		writeFailure(c, fmt.Errorf("未能检查上次连接的 DNS 设置：%w", err))
		return err
	}
	if err = systemVPN(scope, req, c); err != nil {
		writeFailure(c, err)
		return err
	}
	return nil
}

const launchScript = `on run vals
    set bin to quoted form of (item 1 of vals)
    set addr to quoted form of (item 2 of vals)
    set uid to quoted form of (item 3 of vals)
    do shell script (bin & " mac-agent " & addr & " " & uid & " </dev/null >/dev/null 2>&1 &") with prompt "岚桥 VPN 将设置内网路由和内网域名解析。其他流量继续使用本地网络，断开后移除内网设置。" with administrator privileges
end run`

func desktop(ctx context.Context, req connectRequest, sc *bufio.Scanner) error {
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	go func() { sc.Scan(); cancel() }()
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
	go func() { <-ctx.Done(); c.CloseWrite(); c.SetReadDeadline(time.Now().Add(8 * time.Second)) }()
	events := bufio.NewScanner(c)
	for events.Scan() {
		line := events.Text()
		fmt.Println(line)
		if strings.HasPrefix(line, "ERROR ") {
			return nil // Forward the structured error exactly once.
		}
	}
	if events.Err() != nil && ctx.Err() != nil {
		// A timeout waiting for the privileged agent is not confirmation of cleanup.
		writeFailure(os.Stdout, engine.NewCleanupError(events.Err()))
		return nil
	}
	return events.Err()
}

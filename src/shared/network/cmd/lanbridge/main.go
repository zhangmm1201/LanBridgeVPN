package main

import (
	"bufio"
	"bytes"
	"context"
	"crypto/tls"
	"crypto/x509"
	"errors"
	"fmt"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/mikuta0407/secon/internal/config"
	"github.com/mikuta0407/secon/internal/transport"
)

type connectRequest = config.Request

func readRequest(s *bufio.Scanner) (connectRequest, error) {
	if !s.Scan() {
		return connectRequest{}, fmt.Errorf("未收到有效的连接信息")
	}
	return config.Decode(s.Bytes())
}

// The editor sends one line; a bulk import sends a sequence in one process.
// Drain all input on a validation error so the writer can finish normally.
func validateProfiles(sc *bufio.Scanner) error {
	count := 0
	var first error
	badRow := 0
	for sc.Scan() {
		count++
		if first != nil {
			continue
		}
		if _, err := config.Decode(sc.Bytes()); err != nil {
			first = err
			badRow = count
		}
	}
	if sc.Err() != nil || count == 0 {
		return fmt.Errorf("未收到有效的配置数据")
	}
	if first != nil && count > 1 {
		return fmt.Errorf("第 %d 条：%w", badRow, first)
	}
	return first
}

func main() {
	ctx, cancel := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM, syscall.SIGHUP)
	defer cancel()
	if platformCommand(ctx) {
		return
	}
	if len(os.Args) == 2 && os.Args[1] == "download-update" {
		if err := downloadUpdate(ctx, os.Stdin, os.Stdout); err != nil {
			os.Exit(1)
		}
		return
	}
	if len(os.Args) == 2 && os.Args[1] == "check-update" {
		if err := checkUpdate(ctx, os.Stdin, os.Stdout); err != nil {
			fmt.Fprintln(os.Stderr, "暂时无法检查更新，请稍后重试。")
			os.Exit(1)
		}
		return
	}
	if len(os.Args) == 2 && os.Args[1] == "check-cert" {
		sc := bufio.NewScanner(os.Stdin)
		if !sc.Scan() || sc.Text() == "" {
			fmt.Fprintln(os.Stderr, "缺少服务器地址。")
			os.Exit(1)
		}
		result, err := checkCertificate(ctx, sc.Text())
		if err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
		fmt.Println(result)
		return
	}
	if len(os.Args) == 2 && os.Args[1] == "validate" {
		if err := validateProfiles(bufio.NewScanner(os.Stdin)); err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
		return
	}
	fmt.Fprintln(os.Stderr, "请从 VPN 客户端启动")
	os.Exit(2)
}

// Probe without login data. The VPN handshake verifies the same trust decision,
// and clients persist it only after a successful connection.
func checkCertificate(ctx context.Context, target string) (string, error) {
	conn, err := transport.Dial(ctx, transport.Options{Server: target, Timeout: 12 * time.Second})
	if err == nil {
		conn.Close()
		return "SYSTEM", nil
	}
	var failure *tls.CertificateVerificationError
	if !errors.As(err, &failure) || len(failure.UnverifiedCertificates) == 0 {
		return "", fmt.Errorf("无法连接服务器，请检查网络、地址和端口。")
	}
	return certificateCandidate(failure.UnverifiedCertificates[0], time.Now())
}

func certificateCandidate(leaf *x509.Certificate, now time.Time) (string, error) {
	if now.Before(leaf.NotBefore) || now.After(leaf.NotAfter) {
		return "", fmt.Errorf("无法验证服务器身份，请检查系统时间或联系管理员。")
	}
	if !bytes.Equal(leaf.RawIssuer, leaf.RawSubject) ||
		leaf.CheckSignature(leaf.SignatureAlgorithm, leaf.RawTBSCertificate, leaf.Signature) != nil {
		return "", fmt.Errorf("无法验证服务器身份，请检查服务器地址或联系管理员。")
	}
	fp := transport.CertFingerprint(tls.ConnectionState{PeerCertificates: []*x509.Certificate{leaf}})
	return "PIN " + fp, nil
}

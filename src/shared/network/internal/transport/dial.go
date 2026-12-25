package transport

import (
	"context"
	"crypto/sha256"
	"crypto/tls"
	"encoding/hex"
	"errors"
	"fmt"
	"net"
	"strings"
	"time"
)

// The server must either pass system trust or match the profile's pin.
type Options struct {
	Server    string
	PinSHA256 string
	Timeout   time.Duration
}

var ErrPinMismatch = errors.New("服务器身份已变更，已停止连接。请联系管理员获取最新配置。")

func Dial(ctx context.Context, opts Options) (*tls.Conn, error) {
	if opts.Timeout == 0 {
		opts.Timeout = 15 * time.Second
	}
	ctx, cancel := context.WithTimeout(ctx, opts.Timeout)
	defer cancel()

	host, _, err := net.SplitHostPort(opts.Server)
	if err != nil {
		return nil, err
	}

	var d net.Dialer
	raw, err := d.DialContext(ctx, "tcp", opts.Server)
	if err != nil {
		return nil, err
	}

	cfg := &tls.Config{ServerName: host}
	if opts.PinSHA256 != "" {
		// SoftEther サーバは自己署名証明書が普通なので、ピン留めは独自に検証する
		cfg.InsecureSkipVerify = true
		pin := strings.ToLower(strings.ReplaceAll(opts.PinSHA256, ":", ""))
		cfg.VerifyConnection = func(cs tls.ConnectionState) error {
			if got := CertFingerprint(cs); got != pin {
				return ErrPinMismatch
			}
			return nil
		}
	}
	conn := tls.Client(raw, cfg)
	if err := conn.HandshakeContext(ctx); err != nil {
		raw.Close()
		return nil, fmt.Errorf("tls handshake: %w", err)
	}
	return conn, nil
}

// CertFingerprint はサーバ証明書 (リーフ) DER の SHA-256 を hex で返す。
func CertFingerprint(cs tls.ConnectionState) string {
	if len(cs.PeerCertificates) == 0 {
		return ""
	}
	sum := sha256.Sum256(cs.PeerCertificates[0].Raw)
	return hex.EncodeToString(sum[:])
}

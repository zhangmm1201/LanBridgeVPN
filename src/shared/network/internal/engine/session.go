package engine

import (
	"context"
	"net"
	"os"
	"time"

	"github.com/mikuta0407/secon/internal/config"
	"github.com/mikuta0407/secon/internal/proto"
	"github.com/mikuta0407/secon/internal/transport"
)

func session(ctx context.Context, req config.Request, mac net.HardwareAddr, ready func(Link) error) error {
	conn, err := transport.Dial(ctx, transport.Options{Server: req.Server, PinSHA256: req.CertSHA256})
	if err != nil {
		return err
	}
	stop := context.AfterFunc(ctx, func() { conn.Close() })
	sess, _, err := proto.Handshake(conn, proto.LoginConfig{Hub: req.Hub, Username: req.User, Password: req.Password, AuthType: proto.AuthPassword})
	stop()
	if err != nil {
		conn.Close()
		return err
	}
	defer sess.Close()
	if ctx.Err() != nil {
		return ctx.Err()
	}
	// Bound writes during cancellation, including a best-effort DHCP release.
	clear := context.AfterFunc(ctx, func() { conn.SetWriteDeadline(time.Now().Add(time.Second)) })
	defer clear()
	return runNIC(ctx, req, mac, sess, ready)
}

// profileMAC はプロファイル名とホスト名から安定した MAC アドレスを作る。
func profileMAC(name string) net.HardwareAddr {
	host, _ := os.Hostname()
	h := proto.SHA0([]byte("secon-mac:" + host + ":" + name))
	mac := net.HardwareAddr(h[:6])
	mac[0] = 0x5e // ローカル管理・ユニキャスト
	return mac
}

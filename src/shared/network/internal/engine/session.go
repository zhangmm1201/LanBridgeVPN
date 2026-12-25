package engine

import (
	"context"
	"time"

	"github.com/mikuta0407/secon/internal/proto"
	"github.com/mikuta0407/secon/internal/transport"
)

func (c *client) session(ctx context.Context, ready func(Link) error) error {
	req := c.req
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
	// A failed gateway must also unblock a write already in progress (e.g.
	// DHCP renewal) so the session can finish cleaning up before the retry.
	ctx, cancelSession := context.WithCancelCause(ctx)
	defer cancelSession(nil)
	clear := context.AfterFunc(ctx, func() { conn.SetWriteDeadline(time.Now().Add(time.Second)) })
	defer clear()
	return c.runNIC(ctx, cancelSession, sess, ready)
}

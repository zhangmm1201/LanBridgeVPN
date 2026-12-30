package main

import (
	"context"
	"crypto/tls"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"strings"

	"github.com/mikuta0407/secon/internal/engine"
	"github.com/mikuta0407/secon/internal/nic"
	"github.com/mikuta0407/secon/internal/proto"
	"github.com/mikuta0407/secon/internal/transport"
)

// Both transports use the same one-line protocol. Closing the owner stops the session.
func systemVPN(ctx context.Context, r connectRequest, out io.Writer, changes <-chan struct{}) error {
	return engine.Run(ctx, r, engine.Events{
		NetworkChanged: changes,
		Reconnecting:   func() error { _, err := fmt.Fprintln(out, "RECONNECTING"); return err },
		GatewayReachable: func(ok bool) error {
			status := "GATEWAY_UNRESPONSIVE"
			if ok {
				status = "GATEWAY_RESTORED"
			}
			_, err := fmt.Fprintln(out, status)
			return err
		},
		Connected: func(link engine.Link) error {
			data, err := json.Marshal(link)
			if err != nil {
				return err
			}
			_, err = fmt.Fprintf(out, "CONNECTED %s\n", data)
			return err
		},
	})
}

type failure struct {
	Code    string `json:"code"`
	Message string `json:"message"`
}

func describe(err error) failure {
	var cert *tls.CertificateVerificationError
	var server *proto.ServerError
	var cleanup *engine.CleanupError
	switch {
	case errors.As(err, &cleanup):
		return failure{"cleanup", cleanup.Error()}
	case errors.Is(err, transport.ErrPinMismatch):
		return failure{"certificate_changed", transport.ErrPinMismatch.Error()}
	case errors.As(err, &cert):
		return failure{"untrusted_certificate", "无法验证服务器身份，请检查服务器地址或联系管理员。"}
	case errors.Is(err, nic.ErrRouteConflict):
		return failure{"route_conflict", "系统路由已被占用，请检查本地网络或其他 VPN。"}
	case errors.As(err, &server):
		switch server.Code {
		case 7:
			return failure{"auth_type", "服务器不支持当前登录方式。"}
		case 8:
			return failure{"hub", "未找到虚拟 HUB，请核对配置。"}
		case 9:
			return failure{"credentials", "登录失败，请核对用户名和密码。"}
		case 12:
			return failure{"access_denied", "服务器拒绝了访问请求。"}
		}
	}
	return failure{"connection", strings.Join(strings.Fields(err.Error()), " ")}
}
func writeFailure(out io.Writer, err error) {
	data, _ := json.Marshal(describe(err))
	fmt.Fprintf(out, "ERROR %s\n", data)
}

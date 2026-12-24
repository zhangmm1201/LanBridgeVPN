// Package config defines the single validated request accepted by both privileged helpers.
package config

import (
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"unicode"

	"github.com/mikuta0407/secon/internal/nic"
)

const MaxRequestBytes = 32768 // UTF-8 JSON, excluding the line terminator
var hostname = regexp.MustCompile(`(?i)^[a-z0-9]([a-z0-9.-]*[a-z0-9])?$`)

type Request struct {
	Server     string   `json:"server"`
	Hub        string   `json:"hub"`
	User       string   `json:"user"`
	Password   string   `json:"password"`
	CertSHA256 string   `json:"cert_sha256,omitempty"`
	Gateway    string   `json:"gateway,omitempty"`
	DNS        []string `json:"dns,omitempty"`
	Networks   []string `json:"intranet_networks,omitempty"`
	Domains    []string `json:"intranet_domains,omitempty"`
}

func Decode(data []byte) (Request, error) {
	var r Request
	if len(data) > MaxRequestBytes {
		return r, errors.New("连接信息过长，请减少配置项。")
	}
	if err := json.Unmarshal(data, &r); err != nil {
		return r, fmt.Errorf("连接信息格式错误: %w", err)
	}
	if r.Server == "" || strings.TrimSpace(r.Hub) == "" || strings.TrimSpace(r.User) == "" || r.Password == "" {
		return r, fmt.Errorf("服务器、HUB、用户名和密码不能为空")
	}
	if len(r.Hub) > 1024 || len(r.User) > 1024 || len(r.Password) > 8192 || strings.IndexFunc(r.Hub, unicode.IsControl) >= 0 || strings.IndexFunc(r.User, unicode.IsControl) >= 0 {
		return r, errors.New("用户名、HUB 或密码无效或过长")
	}
	host, port, err := net.SplitHostPort(r.Server)
	if err != nil || host == "" {
		return r, fmt.Errorf("服务器请填写 host:port")
	}
	if a, err := netip.ParseAddr(host); err != nil || !a.IsValid() {
		if len(host) > 253 || !hostname.MatchString(host) {
			return r, fmt.Errorf("请填写主机名或 IP 地址，不含协议和路径")
		}
	}
	n, err := strconv.ParseUint(port, 10, 16)
	if err != nil || n < 1 || n > 65535 {
		return r, fmt.Errorf("服务器端口无效")
	}
	if r.CertSHA256 != "" {
		r.CertSHA256 = strings.ToLower(strings.ReplaceAll(r.CertSHA256, ":", ""))
		if len(r.CertSHA256) != 64 {
			return r, fmt.Errorf("SHA-256 证书指纹应为 64 个十六进制字符")
		}
		for _, c := range r.CertSHA256 {
			if !strings.ContainsRune("0123456789abcdef", c) {
				return r, fmt.Errorf("证书指纹只能包含十六进制字符")
			}
		}
	}
	if r.Gateway != "" {
		a, err := netip.ParseAddr(r.Gateway)
		if err != nil || !a.Is4() || !a.IsGlobalUnicast() {
			return r, fmt.Errorf("网关需填写有效的 IPv4 地址")
		}
	}
	if len(r.DNS) > nic.MaxEntries {
		return r, errors.New("DNS 地址最多 32 项")
	}
	for _, d := range r.DNS {
		a, err := netip.ParseAddr(d)
		if err != nil || !a.Is4() || !a.IsGlobalUnicast() {
			return r, fmt.Errorf("DNS 地址无效: %s", d)
		}
	}
	// Only private IPv4 prefixes are eligible. Neither a legacy global flag
	// nor externally supplied default routes may redirect the public Internet.
	if len(r.Networks) > nic.MaxEntries || len(r.Domains) > nic.MaxEntries {
		return r, errors.New("内网网段和内网域名各限 32 项")
	}
	var networks, domains []string
	for _, raw := range r.Networks {
		p, err := netip.ParsePrefix(raw)
		if err != nil || !nic.PrivateNetwork(p) || p != p.Masked() {
			return r, errors.New("内网网段请填写私有 IPv4 网络地址和前缀长度（CIDR）")
		}
		if !slices.Contains(networks, p.String()) {
			networks = append(networks, p.String())
		}
	}
	for _, raw := range r.Domains {
		d := strings.TrimSuffix(strings.ToLower(raw), ".")
		if !nic.InternalDomain(d) {
			return r, errors.New("内网域名请填写完整域名，不含星号、协议或路径")
		}
		if !slices.Contains(domains, d) {
			domains = append(domains, d)
		}
	}
	r.Networks, r.Domains = networks, domains
	return r, nil
}

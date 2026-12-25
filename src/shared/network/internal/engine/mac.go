package engine

import (
	"crypto/rand"
	"errors"
	"net"
	"os"
	"path/filepath"
)

// The adapter belongs to this installation, not to a hostname or portable
// profile. Store just the six address bytes in the helper's private directory.
func loadOrCreateMAC(dir string) (net.HardwareAddr, error) {
	path := filepath.Join(dir, "adapter.mac")
	mac, err := readMAC(path)
	if !errors.Is(err, os.ErrNotExist) {
		return mac, err
	}
	if err := os.MkdirAll(dir, 0700); err != nil {
		return nil, err
	}
	mac = make(net.HardwareAddr, 6)
	rand.Read(mac)
	mac[0] = mac[0]&0xfc | 0x02 // Locally administered, unicast.

	// Publish a complete file without replacing a concurrent creator's MAC.
	tmp, err := os.CreateTemp(dir, ".adapter-*")
	if err != nil {
		return nil, err
	}
	defer os.Remove(tmp.Name())
	_, writeErr := tmp.Write(mac)
	if err := errors.Join(writeErr, tmp.Close()); err != nil {
		return nil, err
	}
	if err := os.Link(tmp.Name(), path); err != nil {
		if errors.Is(err, os.ErrExist) {
			return readMAC(path)
		}
		return nil, err
	}
	return mac, nil
}

func readMAC(path string) (net.HardwareAddr, error) {
	info, err := os.Lstat(path)
	if err != nil {
		return nil, err
	}
	if !info.Mode().IsRegular() || info.Size() != 6 {
		return nil, errors.New("本机虚拟网卡地址文件无效")
	}
	mac, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	if len(mac) != 6 || mac[0]&3 != 2 {
		return nil, errors.New("本机虚拟网卡地址无效")
	}
	return mac, nil
}

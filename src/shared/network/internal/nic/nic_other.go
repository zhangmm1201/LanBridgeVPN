//go:build !linux && !darwin && !windows

package nic

import (
	"errors"
	"net"
	"net/netip"
)

var errUnsupported = errors.New("nic mode is not supported on this platform yet")

func Open(name string, mac net.HardwareAddr, mtu int) (Device, error) { return nil, errUnsupported }

func applyPlatform(dev Device, s Settings, routes []netip.Prefix, _ <-chan struct{}) (Undo, error) {
	return nil, errUnsupported
}

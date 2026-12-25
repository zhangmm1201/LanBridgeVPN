package engine

import "net"

// The privileged agent runs as root, independent of the signed-in user.
func deviceMAC() (net.HardwareAddr, error) {
	return loadOrCreateMAC("/private/var/db/LanBridgeVPN")
}

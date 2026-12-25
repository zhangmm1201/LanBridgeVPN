package engine

import (
	"net"
	"path/filepath"

	"golang.org/x/sys/windows"
)

// LocalSystem's private data directory survives service and app upgrades.
func deviceMAC() (net.HardwareAddr, error) {
	base, err := windows.KnownFolderPath(windows.FOLDERID_LocalAppData, windows.KF_FLAG_CREATE)
	if err != nil {
		return nil, err
	}
	return loadOrCreateMAC(filepath.Join(base, "LanBridgeVPN"))
}

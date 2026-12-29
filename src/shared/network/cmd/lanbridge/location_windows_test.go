package main

import (
	"errors"
	"strings"
	"testing"

	"golang.org/x/sys/windows"
)

func TestInstallPermissions(t *testing.T) {
	const protected = `O:BAG:BAD:(A;;FA;;;BA)(A;;FA;;;SY)(A;;FR;;;BU)`
	for _, tc := range []struct {
		name, path, sddl string
		leaf, reject     bool
	}{
		{"protected root", `C:\`, protected, false, false},
		{"local service owns system root", `C:\`, `O:LSG:BAD:(A;;FR;;;BU)`, false, true},
		{"network service owns system root", `C:\`, `O:NSG:BAD:(A;;FR;;;BU)`, false, true},
		{"individual Administrator owns root", `C:\`, `O:LAG:BAD:(A;;FR;;;BU)`, false, true},
		{"individual Administrator controls root", `C:\`, protected + `(A;;FA;;;LA)`, false, true},
		{"root permits removing children", `C:\`, protected + `(A;;0x40;;;BU)`, false, true},
		{"root permits changing permissions", `D:\`, protected + `(A;;WD;;;BU)`, false, true},
		{"replaceable Program Files", `C:\Program Files`, protected + `(A;;SD;;;BU)`, false, true},
		{"writable target", `C:\Program Files\LanBridgeVPN`, protected + `(A;;FW;;;BU)`, true, true},
		{"protected target", `D:\岚桥 VPN`, protected, true, false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			sd, err := windows.SecurityDescriptorFromString(tc.sddl)
			if err != nil {
				t.Fatal(err)
			}
			err = checkInstallPermissions(tc.path, tc.leaf, sd)
			if (err != nil) != tc.reject || (err != nil && !strings.Contains(err.Error(), tc.path)) {
				t.Fatalf("got %v for %s; reject=%v", err, tc.path, tc.reject)
			}
		})
	}
}

func TestRegisteredInstallLocation(t *testing.T) {
	const defaultDir = `C:\Program Files\LanBridgeVPN`
	for _, tc := range []struct {
		name, value string
		kind        uint32
		readErr     error
		want        string
		reject      bool
	}{
		{"missing value", "", 0, windows.ERROR_FILE_NOT_FOUND, "", false},
		{"empty value", "", windows.REG_SZ, nil, "", false},
		{"default", defaultDir, windows.REG_SZ, nil, defaultDir, false},
		{"trailing separator", defaultDir + `\`, windows.REG_SZ, nil, defaultDir, false},
		{"custom", `D:\岚桥 VPN\`, windows.REG_SZ, nil, `D:\岚桥 VPN`, false},
		{"drive root", `D:\`, windows.REG_SZ, nil, "", true},
		{"parent traversal", `C:\Program Files\..\Other`, windows.REG_SZ, nil, "", true},
		{"share", `\\server\share\VPN`, windows.REG_SZ, nil, "", true},
		{"relative", `app\LanBridgeVPN`, windows.REG_SZ, nil, "", true},
		{"wrong type", defaultDir, windows.REG_EXPAND_SZ, nil, "", true},
		{"access denied", "", 0, windows.ERROR_ACCESS_DENIED, "", true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			got, err := registeredInstallLocation(tc.value, tc.kind, tc.readErr)
			if got != tc.want || (err != nil) != tc.reject {
				t.Fatalf("got %q, %v; want %q, reject=%v", got, err, tc.want, tc.reject)
			}
			if tc.reject && tc.readErr != nil && !errors.Is(err, tc.readErr) {
				t.Fatalf("lost registry error: %v", err)
			}
		})
	}
}

package engine

import (
	"bytes"
	"errors"
	"net"
	"os"
	"path/filepath"
	"sync"
	"testing"

	"github.com/insomniacslk/dhcp/dhcpv4"
	"github.com/mikuta0407/secon/internal/l2"
)

func TestSameHostnameDifferentDHCPClients(t *testing.T) {
	// Capture the first outbound DHCP frame without opening a network device.
	discover := func(dir string) []byte {
		t.Helper()
		mac, err := loadOrCreateMAC(dir)
		if err != nil {
			t.Fatal(err)
		}
		if len(mac) != 6 || mac[0]&3 != 2 {
			t.Fatalf("not a locally administered unicast MAC: %s", mac)
		}
		var frame []byte
		dhcp := l2.NewDHCPClient(mac, "MacBook-Pro", func(f []byte) error {
			frame = f
			return errors.New("captured")
		})
		_, _ = dhcp.Acquire(t.Context())
		p, ok := l2.ParseUDP(frame)
		if !ok || !bytes.Equal(p.SrcMAC, mac) {
			t.Fatal("unexpected Ethernet source address")
		}
		msg, err := dhcpv4.FromBytes(p.Payload)
		if err != nil || !bytes.Equal(msg.ClientHWAddr, mac) {
			t.Fatal("unexpected DHCP hardware address", err)
		}
		id := msg.GetOneOption(dhcpv4.OptionClientIdentifier)
		if !bytes.Equal(id, append([]byte{1}, mac...)) {
			t.Fatal("unexpected DHCP client identifier")
		}
		return id
	}
	first, second := t.TempDir(), t.TempDir()
	a, b := discover(first), discover(second)
	if bytes.Equal(a, b) {
		t.Fatal("two devices with the same hostname share a DHCP identity")
	}
	if !bytes.Equal(a, discover(first)) || !bytes.Equal(b, discover(second)) {
		t.Fatal("VPN restart changed a device's DHCP identity")
	}
}

func TestConcurrentMACCreation(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "new")
	var wg sync.WaitGroup
	results := make([]net.HardwareAddr, 12)
	start := make(chan struct{})
	for i := range results {
		wg.Go(func() {
			<-start
			mac, err := loadOrCreateMAC(dir)
			if err != nil {
				t.Error(err)
			}
			results[i] = mac
		})
	}
	close(start)
	wg.Wait()
	saved, err := loadOrCreateMAC(dir)
	if err != nil {
		t.Fatal(err)
	}
	for _, mac := range results {
		if !bytes.Equal(mac, saved) {
			t.Fatal("concurrent clients did not use the same saved MAC")
		}
	}
}

func TestRejectDamagedMAC(t *testing.T) {
	dir := t.TempDir()
	for _, data := range [][]byte{{2}, {3, 1, 2, 3, 4, 5}, {0, 1, 2, 3, 4, 5}} {
		if err := os.WriteFile(filepath.Join(dir, "adapter.mac"), data, 0600); err != nil {
			t.Fatal(err)
		}
		if _, err := loadOrCreateMAC(dir); err == nil {
			t.Fatal("invalid MAC accepted")
		}
	}
}

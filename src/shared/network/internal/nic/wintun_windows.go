package nic

import (
	"errors"
	"fmt"
	"net"
	"os"
	"path/filepath"
	"sync"
	"unsafe"

	"github.com/mikuta0407/secon/internal/l2"
	"golang.org/x/sys/windows"
)

// Only load the installer-provided library from the protected service directory.
func wintunDLL() *windows.LazyDLL {
	exe, err := os.Executable()
	if err != nil {
		panic(err)
	}
	return windows.NewLazyDLL(filepath.Join(filepath.Dir(exe), "wintun.dll"))
}

var (
	wt             = wintunDLL()
	createAdapter  = wt.NewProc("WintunCreateAdapter")
	closeAdapter   = wt.NewProc("WintunCloseAdapter")
	getLUID        = wt.NewProc("WintunGetAdapterLUID")
	startSession   = wt.NewProc("WintunStartSession")
	endSession     = wt.NewProc("WintunEndSession")
	readEvent      = wt.NewProc("WintunGetReadWaitEvent")
	receivePacket  = wt.NewProc("WintunReceivePacket")
	releasePacket  = wt.NewProc("WintunReleaseReceivePacket")
	allocatePacket = wt.NewProc("WintunAllocateSendPacket")
	sendPacket     = wt.NewProc("WintunSendPacket")
)

type winDevice struct {
	adapter, session uintptr
	luid             uint64
	emu              *l2.Emulator
	stop, ready      windows.Handle
	in               chan []byte
	done, exited     chan struct{}
	err              error
	once             sync.Once
	send             sync.Mutex
}

func (*winDevice) Name() string                                       { return "LanBridge VPN" }
func (d *winDevice) ProbeGateway() (<-chan struct{}, <-chan struct{}) { return d.emu.ProbeGateway() }

func Open(_ string, mac net.HardwareAddr, _ int) (Device, error) {
	for _, proc := range []*windows.LazyProc{createAdapter, closeAdapter, getLUID, startSession, endSession, readEvent, receivePacket, releasePacket, allocatePacket, sendPacket} {
		if err := proc.Find(); err != nil {
			return nil, fmt.Errorf("无法加载 Wintun，请重新安装客户端：%w", err)
		}
	}
	d := &winDevice{emu: l2.NewEmulator(mac), in: make(chan []byte, 256), done: make(chan struct{}), exited: make(chan struct{})}
	name, _ := windows.UTF16PtrFromString(d.Name())
	kind, _ := windows.UTF16PtrFromString("LanBridge")
	h, _, err := createAdapter.Call(uintptr(unsafe.Pointer(name)), uintptr(unsafe.Pointer(kind)), 0)
	if h == 0 {
		return nil, fmt.Errorf("无法创建虚拟网卡：%w", err)
	}
	d.adapter = h
	getLUID.Call(h, uintptr(unsafe.Pointer(&d.luid)))
	session, _, err := startSession.Call(h, 4<<20)
	if session == 0 {
		closeAdapter.Call(h)
		return nil, fmt.Errorf("无法启动 Wintun：%w", err)
	}
	d.session = session
	ev, _, _ := readEvent.Call(session)
	d.ready = windows.Handle(ev)
	d.stop, err = windows.CreateEvent(nil, 1, 0, nil)
	if err != nil {
		endSession.Call(session)
		closeAdapter.Call(h)
		return nil, err
	}
	go d.receive()
	return d, nil
}
func (d *winDevice) receive() {
	defer close(d.exited)
	defer close(d.in)
	d.err = os.ErrClosed
	for {
		select {
		case <-d.done:
			return
		default:
		}
		var n uint32
		ptr, _, err := receivePacket.Call(d.session, uintptr(unsafe.Pointer(&n)))
		if ptr == 0 {
			if !errors.Is(err, windows.ERROR_NO_MORE_ITEMS) {
				d.err = err
				return
			}
			which, waitErr := windows.WaitForMultipleObjects([]windows.Handle{d.stop, d.ready}, false, windows.INFINITE)
			if waitErr != nil {
				d.err = waitErr
				return
			}
			if which == windows.WAIT_OBJECT_0 {
				return
			}
			continue
		}
		data := unsafe.Slice((*byte)(unsafe.Pointer(ptr)), int(n))
		var packet []byte
		if len(data) >= 20 && data[0]>>4 == 4 {
			packet = append([]byte(nil), data...)
		}
		releasePacket.Call(d.session, ptr)
		if packet != nil {
			select {
			case d.in <- packet:
			case <-d.done:
				return
			}
		}
	}
}
func (d *winDevice) ReadFrame(buf []byte) (int, error) {
	for {
		select {
		case <-d.done:
			return 0, os.ErrClosed
		case f := <-d.emu.Out():
			return copy(buf, f), nil
		case pkt, ok := <-d.in:
			if !ok {
				return 0, d.err
			}
			if f := d.emu.ToVPN(pkt); f != nil {
				return copy(buf, f), nil
			}
		}
	}
}
func (d *winDevice) WriteFrame(frame []byte) error {
	packet := d.emu.FromVPN(frame)
	if len(packet) < 20 || len(packet) > 65535 || packet[0]>>4 != 4 {
		return nil
	}
	d.send.Lock()
	defer d.send.Unlock()
	if d.session == 0 {
		return os.ErrClosed
	}
	ptr, _, err := allocatePacket.Call(d.session, uintptr(len(packet)))
	if ptr == 0 {
		if errors.Is(err, windows.ERROR_BUFFER_OVERFLOW) {
			return nil
		}
		return err
	}
	copy(unsafe.Slice((*byte)(unsafe.Pointer(ptr)), len(packet)), packet)
	sendPacket.Call(d.session, ptr)
	return nil
}
func (d *winDevice) Close() error {
	d.once.Do(func() {
		close(d.done)
		windows.SetEvent(d.stop)
		<-d.exited
		d.send.Lock()
		defer d.send.Unlock()
		endSession.Call(d.session)
		d.session = 0
		closeAdapter.Call(d.adapter)
		windows.CloseHandle(d.stop)
	})
	return nil
}

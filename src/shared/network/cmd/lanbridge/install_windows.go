package main

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"time"
	"unsafe"

	"github.com/mikuta0407/secon/internal/nic"
	"golang.org/x/sys/windows"
)

// Called by the elevated installer, never exposed over the client pipe.
func manageService(action string) (err error) {
	base, err := installLocation()
	if err != nil || base == "" {
		return errors.New("无法读取岚桥 VPN 的安装位置")
	}
	exe, err := os.Executable()
	if err != nil {
		return err
	}
	if !strings.EqualFold(exe, filepath.Join(base, "app", "LanBridgeService.exe")) {
		return errors.New("需要在安装位置操作服务")
	}
	bin := `"` + exe + `" service`
	manager, err := windows.OpenSCManager(nil, nil, windows.SC_MANAGER_CONNECT|windows.SC_MANAGER_CREATE_SERVICE)
	if err != nil {
		return err
	}
	defer windows.CloseServiceHandle(manager)
	name, _ := windows.UTF16PtrFromString(serviceName)
	h, err := windows.OpenService(manager, name, windows.SERVICE_ALL_ACCESS)
	if errors.Is(err, windows.ERROR_SERVICE_DOES_NOT_EXIST) {
		if action != "install" {
			return nic.CleanDNS()
		}
		display, _ := windows.UTF16PtrFromString("岚桥 VPN 网络服务")
		path, _ := windows.UTF16PtrFromString(bin)
		h, err = windows.CreateService(manager, name, display, windows.SERVICE_ALL_ACCESS, windows.SERVICE_WIN32_OWN_PROCESS, windows.SERVICE_AUTO_START, windows.SERVICE_ERROR_NORMAL, path, nil, nil, nil, nil, nil)
		if err != nil {
			return err
		}
		defer windows.CloseServiceHandle(h)
		defer func() {
			if err != nil {
				_ = windows.DeleteService(h)
			}
		}()
	} else if err != nil {
		return err
	} else {
		defer windows.CloseServiceHandle(h)
		var n uint32
		var data [8192]byte
		config := (*windows.QUERY_SERVICE_CONFIG)(unsafe.Pointer(&data[0]))
		if err = windows.QueryServiceConfig(h, config, uint32(len(data)), &n); err != nil {
			return err
		}
		if !strings.EqualFold(windows.UTF16PtrToString(config.BinaryPathName), bin) {
			return errors.New("服务名称已被其他程序使用")
		}
	}
	if action == "install" {
		restart := windows.SC_ACTION{Type: windows.SC_ACTION_RESTART, Delay: 4000}
		recovery := windows.SERVICE_FAILURE_ACTIONS{ResetPeriod: 86400, ActionsCount: 1, Actions: &restart}
		if err = windows.ChangeServiceConfig2(h, windows.SERVICE_CONFIG_FAILURE_ACTIONS, (*byte)(unsafe.Pointer(&recovery))); err != nil {
			return err
		}
		if err = windows.StartService(h, 0, nil); err != nil && !errors.Is(err, windows.ERROR_SERVICE_ALREADY_RUNNING) {
			return err
		}
		return waitState(h, windows.SERVICE_RUNNING)
	}
	var status windows.SERVICE_STATUS
	if err = windows.ControlService(h, windows.SERVICE_CONTROL_STOP, &status); err != nil && !errors.Is(err, windows.ERROR_SERVICE_NOT_ACTIVE) && !errors.Is(err, windows.ERROR_SERVICE_CANNOT_ACCEPT_CTRL) {
		return err
	}
	if err = waitState(h, windows.SERVICE_STOPPED); err != nil {
		return err
	}
	if action == "uninstall" {
		if err = nic.CleanDNS(); err != nil {
			return err
		}
		return windows.DeleteService(h)
	}
	return nil
}
func waitState(h windows.Handle, want uint32) error {
	end := time.Now().Add(95 * time.Second)
	for time.Now().Before(end) {
		var st windows.SERVICE_STATUS_PROCESS
		var n uint32
		if err := windows.QueryServiceStatusEx(h, windows.SC_STATUS_PROCESS_INFO, (*byte)(unsafe.Pointer(&st)), uint32(unsafe.Sizeof(st)), &n); err != nil {
			return err
		}
		if st.CurrentState == want {
			return nil
		}
		if st.CurrentState == windows.SERVICE_STOPPED {
			return fmt.Errorf("服务启动失败：%d", st.Win32ExitCode)
		}
		time.Sleep(250 * time.Millisecond)
	}
	return errors.New("等待网络服务超时")
}

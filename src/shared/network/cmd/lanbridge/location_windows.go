package main

import (
	"errors"
	"os"
	"path/filepath"
	"strings"
	"unicode/utf16"
	"unsafe"

	"golang.org/x/sys/windows"
)

// NSIS is a 32-bit bootstrapper; both sides must use the 64-bit machine key.
func installLocation() (string, error) {
	subkey, _ := windows.UTF16PtrFromString(`SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\LanBridgeVPN`)
	var key windows.Handle
	err := windows.RegOpenKeyEx(windows.HKEY_LOCAL_MACHINE, subkey, 0, windows.KEY_QUERY_VALUE|windows.KEY_WOW64_64KEY, &key)
	if errors.Is(err, windows.ERROR_FILE_NOT_FOUND) {
		return "", nil
	}
	if err != nil {
		return "", err
	}
	defer windows.RegCloseKey(key)
	name, _ := windows.UTF16PtrFromString("InstallLocation")
	var buf [260]uint16
	var kind uint32
	size := uint32(unsafe.Sizeof(buf))
	if err := windows.RegQueryValueEx(key, name, nil, &kind, (*byte)(unsafe.Pointer(&buf[0])), &size); err != nil {
		return "", err
	}
	path := windows.UTF16ToString(buf[:])
	if kind != windows.REG_SZ || !filepath.IsAbs(path) || filepath.Clean(path) != path {
		return "", errors.New("安装位置记录无效")
	}
	return path, nil
}

// The service runs as LocalSystem. Create a dedicated directory with an
// explicit, inheritable ACL before NSIS extracts or executes any files there.
func prepareInstall(dir string) error {
	old, err := installLocation()
	if err != nil {
		return err
	}
	if !filepath.IsAbs(dir) || len(filepath.VolumeName(dir)) != 2 || filepath.Clean(dir) != dir ||
		len(dir) <= 3 || len(utf16.Encode([]rune(dir))) > 170 || strings.ContainsAny(dir[2:], `:%"`) {
		return errors.New("请选择本机磁盘上的独立文件夹，路径长度不超过 170 个字符")
	}
	for _, part := range strings.Split(dir[3:], `\`) {
		if strings.TrimRight(part, ". ") != part || !filepath.IsLocal(part) {
			return errors.New("安装路径包含无效的文件夹名")
		}
	}
	if old != "" && !strings.EqualFold(dir, old) {
		a, b := strings.ToLower(dir)+`\`, strings.ToLower(old)+`\`
		if strings.HasPrefix(a, b) || strings.HasPrefix(b, a) {
			return errors.New("新旧安装目录不能互相包含")
		}
	}
	drive, _ := windows.UTF16PtrFromString(dir[:3])
	var flags uint32
	if windows.GetDriveType(drive) != windows.DRIVE_FIXED ||
		windows.GetVolumeInformation(drive, nil, 0, nil, nil, &flags, nil, 0) != nil || flags&windows.FILE_PERSISTENT_ACLS == 0 {
		return errors.New("请选择支持文件权限的本机固定磁盘")
	}
	sd, err := windows.SecurityDescriptorFromString("O:BAG:BAD:P(A;OICI;FA;;;SY)(A;OICI;FA;;;BA)(A;OICI;GRGX;;;BU)")
	if err != nil {
		return err
	}
	sa := windows.SecurityAttributes{SecurityDescriptor: sd}
	sa.Length = uint32(unsafe.Sizeof(sa))
	path := dir[:3]
	for _, part := range strings.Split(dir[3:], `\`) {
		if err := checkInstallDir(path, false); err != nil {
			return err
		}
		path = filepath.Join(path, part)
		ptr, _ := windows.UTF16PtrFromString(path)
		attrs, err := windows.GetFileAttributes(ptr)
		if errors.Is(err, windows.ERROR_FILE_NOT_FOUND) {
			if err := windows.CreateDirectory(ptr, &sa); err != nil {
				return err
			}
			continue
		}
		if err != nil || attrs&(windows.FILE_ATTRIBUTE_REPARSE_POINT|windows.FILE_ATTRIBUTE_DIRECTORY) != windows.FILE_ATTRIBUTE_DIRECTORY {
			return errors.New("安装路径不可用或包含目录链接")
		}
		if path == dir && !strings.EqualFold(dir, old) {
			entries, err := os.ReadDir(dir)
			if err != nil || len(entries) != 0 {
				return errors.New("请使用空目录或新建文件夹")
			}
			// A pre-existing empty folder must already be protected. Never
			// replace an existing folder or alter its owner's permissions.
		}
	}
	return checkInstallDir(dir, true)
}

// Parent directories may allow creating siblings, but must not allow replacing
// the service tree. Existing Program Files installations also trust Windows TI.
func checkInstallDir(path string, leaf bool) error {
	sd, err := windows.GetNamedSecurityInfo(path, windows.SE_FILE_OBJECT, windows.OWNER_SECURITY_INFORMATION|windows.DACL_SECURITY_INFORMATION)
	if err != nil {
		return err
	}
	trusted := func(sid *windows.SID) bool {
		return sid != nil && (sid.IsWellKnown(windows.WinLocalSystemSid) || sid.IsWellKnown(windows.WinBuiltinAdministratorsSid) ||
			sid.String() == "S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464")
	}
	unsafePath := errors.New("此目录允许普通用户替换服务文件，请使用默认目录或受保护的位置")
	owner, _, err := sd.Owner()
	if err != nil || !trusted(owner) {
		return unsafePath
	}
	acl, _, err := sd.DACL()
	if err != nil || acl == nil {
		return unsafePath
	}
	const deleteChild = 0x40
	mask := windows.ACCESS_MASK(windows.WRITE_DAC | windows.WRITE_OWNER | windows.GENERIC_ALL | deleteChild)
	if len(path) > 3 {
		mask |= windows.DELETE
	}
	if leaf {
		mask |= windows.FILE_WRITE_DATA | windows.FILE_APPEND_DATA | windows.GENERIC_WRITE
	}
	for i := uint32(0); i < uint32(acl.AceCount); i++ {
		var ace *windows.ACCESS_ALLOWED_ACE
		if err := windows.GetAce(acl, i, &ace); err != nil {
			return err
		}
		if ace.Header.AceFlags&windows.INHERIT_ONLY_ACE != 0 || ace.Header.AceType == windows.ACCESS_DENIED_ACE_TYPE || ace.Mask&mask == 0 {
			continue
		}
		if ace.Header.AceType != windows.ACCESS_ALLOWED_ACE_TYPE || !trusted((*windows.SID)(unsafe.Pointer(&ace.SidStart))) {
			return unsafePath
		}
	}
	return nil
}

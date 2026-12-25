"""Package a standalone installer and verify the client copied from its image."""
import os
import plistlib
import shutil
import stat
import subprocess
import zipfile

from .project import APP, ASSETS, BUNDLE_ID, GUI, HELPER, MACOS, SOURCES, VOLUME

INSTALLER = '安装' + APP
PAYLOAD = 'Contents/Helpers/' + APP


def run(*args, **kwargs):
    return subprocess.run(args, check=True, **kwargs)


def create_dmg(stage, image):
    # The installer has a separate identity so Finder launches it even when the
    # installed client is already running. Only the signed inner app is installed.
    installer = stage / INSTALLER
    contents = installer / 'Contents'
    for folder in ('MacOS', 'Resources', 'Helpers'):
        (contents / folder).mkdir(parents=True)
    client = installer / PAYLOAD
    (stage / APP).rename(client)
    original = client / 'Contents'
    info = plistlib.loads((original / 'Info.plist').read_bytes())
    info.update(CFBundleIdentifier=BUNDLE_ID + '.installer', CFBundleName='安装' + VOLUME,
                CFBundleDisplayName='安装' + VOLUME, CFBundleExecutable='LanBridgeInstaller',
                LSUIElement=True)
    (contents / 'Info.plist').write_bytes(plistlib.dumps(info))
    shutil.copy(original / 'MacOS' / GUI, contents / 'MacOS/LanBridgeInstaller')
    shutil.copyfile(original / 'Resources/LanBridge.icns', contents / 'Resources/LanBridge.icns')
    run('/usr/bin/codesign', '--force', '--sign', '-', '--timestamp=none', installer)
    # 0.9.7 and 0.9.8 use ditto on the root path. Hide just the link, never the app.
    link = stage / APP
    link.symlink_to(client.relative_to(stage))
    # hdiutil -srcfolder preserves Finder's invisible flag, not chflags on symlinks.
    run('/usr/bin/xattr', '-swx', 'com.apple.FinderInfo', '00' * 8 + '40' + '00' * 23, link)
    shutil.copyfile(ASSETS / 'InstallerLayout.bin', stage / '.DS_Store')
    shutil.copyfile(ASSETS / 'Installer.tiff', stage / '.install.tiff')
    run('/usr/bin/hdiutil', 'create', '-quiet', '-volname', VOLUME, '-fs', 'HFS+',
        '-format', 'UDZO', '-srcfolder', stage, image)


def verify_dmg(image, tmp, arch, *, test=False):
    run('/usr/bin/hdiutil', 'verify', '-quiet', image)
    mount = tmp / 'mounted'
    mount.mkdir()
    restored = tmp / 'Applications' / APP
    restored.parent.mkdir()
    run('/usr/bin/hdiutil', 'attach', '-quiet', '-readonly', '-nobrowse', '-noautoopen',
        '-mountpoint', mount, image)
    try:
        visible = {p.name for p in mount.iterdir() if not p.name.startswith('.')
                   and not p.lstat().st_flags & stat.UF_HIDDEN}
        installer = mount / INSTALLER
        if visible != {INSTALLER} or (mount / APP).resolve() != (installer / PAYLOAD).resolve():
            raise SystemExit('安装镜像入口或内置更新路径不正确。')
        run('/usr/bin/codesign', '--verify', '--deep', '--strict', installer)
        if not all((mount / f).is_file() for f in ('.DS_Store', '.install.tiff')):
            raise SystemExit('安装镜像缺少窗口布局或背景。')
        run('/usr/bin/ditto', mount / APP, restored)
        if restored.is_symlink() or restored.stat().st_flags & stat.UF_HIDDEN:
            raise SystemExit('复制后的客户端必须是可见的独立应用。')
        if test:
            probe = tmp / 'test-eject'
            run('/usr/bin/xcrun', '--sdk', 'macosx', 'swiftc', SOURCES / 'application/InstallerImage.swift',
                MACOS / 'tests/installer/main.swift', '-o', probe)
            run(probe, installer, restored, timeout=30)
    finally:
        if os.path.ismount(mount):
            run('/usr/bin/hdiutil', 'detach', '-quiet', mount)
    run('/usr/bin/codesign', '--verify', '--deep', '--strict', restored)
    with zipfile.ZipFile(restored / 'Contents/Resources/Source.zip') as source:
        if source.testzip() is not None:
            raise SystemExit('应用内的源码包已损坏。')
    mac = restored / 'Contents/MacOS'
    for name in (GUI, HELPER):
        actual = subprocess.check_output(['/usr/bin/lipo', '-archs', mac / name], text=True).strip()
        if actual != arch or not os.access(mac / name, os.X_OK):
            raise SystemExit(f'{name} 架构或执行权限不正确，目标 {arch}，实际 {actual}')
    print('DMG 挂载、安装复制、签名、源码及架构检查通过：' + arch, flush=True)
    return mac

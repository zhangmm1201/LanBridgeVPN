"""Create drag-to-install images and verify a temporary copy."""
import os
import shutil
import subprocess
import zipfile

from .project import APP, ASSETS, GUI, HELPER, VOLUME


def run(*args, **kwargs):
    return subprocess.run(args, check=True, **kwargs)


def create_dmg(stage, image):
    # The Finder layout uses the volume name, the two icon names and .install.tiff.
    (stage / 'Applications').symlink_to('/Applications')
    shutil.copyfile(ASSETS / 'InstallerLayout.bin', stage / '.DS_Store')
    shutil.copyfile(ASSETS / 'Installer.tiff', stage / '.install.tiff')
    run('/usr/bin/hdiutil', 'create', '-quiet', '-volname', VOLUME, '-fs', 'HFS+',
        '-format', 'UDZO', '-srcfolder', stage, image)


def verify_dmg(image, tmp, arch):
    run('/usr/bin/hdiutil', 'verify', '-quiet', image)
    mount = tmp / 'mounted'
    mount.mkdir()
    restored = tmp / 'Applications' / APP
    restored.parent.mkdir()
    run('/usr/bin/hdiutil', 'attach', '-quiet', '-readonly', '-nobrowse', '-noautoopen',
        '-mountpoint', mount, image)
    try:
        visible = {p.name for p in mount.iterdir() if not p.name.startswith('.')}
        if visible != {APP, 'Applications'} or os.readlink(mount / 'Applications') != '/Applications':
            raise SystemExit('安装镜像内容或「应用程序」快捷方式不正确。')
        if not all((mount / f).is_file() for f in ('.DS_Store', '.install.tiff')):
            raise SystemExit('安装镜像缺少窗口布局或背景。')
        run('/usr/bin/ditto', mount / APP, restored)
    finally:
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

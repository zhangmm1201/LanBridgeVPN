"""The standalone source release and both installers use the same public inputs."""
import hashlib
from pathlib import Path
import tempfile
import zipfile

from .project import CONFIG, LICENSES, NETWORK, ROOT


# Reviewed public template. Local changes belong in a separate copy, never in a release.
EXAMPLE_SHA256 = '5fbb3f47c3f23e9141da976b2465823c7d4a16105b75b89fd8005e0c5e2bb528'


def public_example():
    data = (CONFIG / 'example.json').read_bytes().replace(b'\r\n', b'\n')
    if hashlib.sha256(data).hexdigest() != EXAMPLE_SHA256:
        raise SystemExit('公开模板 config/example.json 已改动，已停止打包。请恢复模板，另存个人配置。')
    return data


def source_files(*, windows):
    # Explicit names for resources, documents, scripts and all JSON. Only collect
    # source extensions within their own trees, not arbitrary workstation files.
    files = {
        '': '.gitignore README.md LICENSE THIRD_PARTY_LICENSES.txt build.py',
        'config': 'release.json release-notes.md toolchain.json example.json',
        'build_tools': '__init__.py project.py compiler.py bundle.py source.py macos.py dmg.py build.command README.md',
        'assets': 'LanBridge.icns Dawn.png Dusk.png QuickStart.png Installer.tiff InstallerLayout.bin art.py',
        'src/macos/tests': '__init__.py run.py mock_helper.py',
        'src/shared': 'README.md',
        'src/shared/interop': 'main.swift profile-v3.json validation.json',
        'src/shared/network': 'go.mod go.sum LICENSE NOTICE docs/PROTOCOL.md vendor/modules.txt',
    }
    trees = {
        'src/macos/app': {'.swift'},
        'src/macos/tests': {'.swift'},
        'src/shared/network/cmd': {'.go'},
        'src/shared/network/internal': {'.go'},
        'src/shared/network/vendor': {'.go', '.s', '.c', '.m'},
    }
    if windows:
        files['.github/workflows'] = 'release.yml'
        files['build_tools'] += ' windows.py build.bat release.py'
        files['src/windows'] = ('README.md Directory.Build.props Setup.nsi app/LanBridge.ico '
                                'app/LanBridgeVPN.csproj tests/Tests.csproj tests/Check-Installation.ps1')
        for name in ('app', 'core', 'tests'):
            trees['src/windows/' + name] = {'.cs', '.xaml'}

    inputs = {ROOT / folder / name for folder, names in files.items() for name in names.split()}
    vendor_files = {'LICENSE', 'license', 'COPYING', 'AUTHORS', 'PATENTS', 'README.md',
                    'readme.md', 'CONTRIBUTORS.md', 'mkall.sh', 'mkerrors.sh',
                    'mkknownfolderids.bash', 'mkerrors.bash'}
    ignored = {'bin', 'obj', 'TestResults', '__pycache__', 'xcuserdata', 'private', 'local'}
    for folder, suffixes in trees.items():
        base = ROOT / folder
        if not base.is_dir() or base.resolve() != base:
            raise SystemExit(f'缺少源码目录或目录指向其他位置：{folder}')
        for path in base.rglob('*'):
            parts = path.relative_to(base).parts
            if any(p.startswith('.') or p in ignored for p in parts):
                continue
            if path.suffix in suffixes or (base == NETWORK / 'vendor' and path.name in vendor_files):
                inputs.add(path)
    for path in sorted(inputs):
        if not path.is_file() or path.resolve() != path:
            raise SystemExit(f'发布文件缺失或为链接：{path.relative_to(ROOT)}')
        yield path


def check_notices(paths):
    vendor = NETWORK / 'vendor'
    notices = LICENSES.read_text(encoding='utf-8')
    required = [NETWORK / 'LICENSE', NETWORK / 'NOTICE']
    for line in (vendor / 'modules.txt').read_text(encoding='utf-8').splitlines():
        if not line.startswith('# '):
            continue
        module, version = line.split()[1:3]
        matches = [p for p in paths if p.parent == vendor / module and p.name.lower() in ('license', 'copying')]
        if not matches or f'{module}@{version}/' not in notices:
            raise SystemExit(f'请核对 {module} {version} 的许可证和 {LICENSES.name}。')
        required.extend(matches)
    for path in required:
        text = path.read_text(encoding='utf-8').strip()
        if not text or text not in notices:
            raise SystemExit(f'{LICENSES.name} 缺少许可或声明：{path.relative_to(ROOT)}')


def archive_source(destination, *, windows):
    paths = list(source_files(windows=windows))
    check_notices(paths)
    example = public_example()
    # Stage in the destination directory so failed checks never leave a partial release.
    with tempfile.TemporaryDirectory(dir=destination.parent) as folder:
        temp = Path(folder) / 'Source.zip'
        with zipfile.ZipFile(temp, 'w') as archive:
            for path in paths:
                name = path.relative_to(ROOT).as_posix()
                # Fixed timestamps and permissions avoid exposing local file metadata.
                info = zipfile.ZipInfo(name)
                info.create_system = 3
                executable = name == 'build.py' or path.suffix in ('.command', '.sh', '.bash')
                info.external_attr = (0o100755 if executable else 0o100644) << 16
                data = example if path == CONFIG / 'example.json' else path.read_bytes()
                archive.writestr(info, data, compress_type=zipfile.ZIP_DEFLATED)
        temp.replace(destination)

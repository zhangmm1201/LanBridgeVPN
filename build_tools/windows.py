"""Build independent, self-contained Windows x64 or ARM64 installers."""
import hashlib
import json
import os
import platform
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
import urllib.request
import zipfile

from .bundle import stage_example
from .project import BUILD, DIST, INTEROP, LICENSE, LICENSES, NETWORK, SOURCES, WINDOWS
from .source import archive_source

CACHE = BUILD / 'windows'
WINTUN = 'wintun-0.14.1.zip'
SHA256 = '07c256185d6ee3652e09fa55c0b673e2624b565e02c4b9091c79ca7d2f24ef51'
TARGETS = {
    'x64': dict(rid='win-x64', goarch='amd64', machine=0x8664, label='x64'),
    'arm64': dict(rid='win-arm64', goarch='arm64', machine=0xAA64, label='ARM64'),
}


def mac_tools(release):
    """Reuse the project's Mac toolchain without changing the user's shell."""
    from .compiler import compiler
    if not shutil.which('dotnet') and (BUILD / 'dotnet-sdk/dotnet').is_file():
        os.environ['PATH'] = str(BUILD / 'dotnet-sdk') + os.pathsep + os.environ['PATH']
        os.environ.setdefault('DOTNET_CLI_HOME', str(BUILD / 'dotnet-home'))
        os.environ.setdefault('NUGET_PACKAGES', str(BUILD / 'packages'))
    if not shutil.which('makensis'):
        for nsis in sorted((BUILD / 'makensis').glob('*/bin/makensis'), reverse=True):
            share = nsis.parents[1] / 'share/nsis'
            if (share / 'Include/x64.nsh').is_file():
                os.environ['PATH'] = str(nsis.parent) + os.pathsep + os.environ['PATH']
                os.environ.setdefault('NSISDIR', str(share))
                break
    os.environ.setdefault('GOCACHE', str(BUILD / 'gocache'))
    return compiler(release)


def run(*cmd, **kwargs):
    subprocess.run(cmd, check=True, **kwargs)


def driver(folder, target):
    source = CACHE / WINTUN
    if not source.exists():
        with urllib.request.urlopen('https://www.wintun.net/builds/' + WINTUN, timeout=90) as response:
            data = response.read(2 * 1024 * 1024)
        if hashlib.sha256(data).hexdigest() != SHA256:
            raise SystemExit('Wintun 下载校验失败。')
        source.write_bytes(data)
    if hashlib.sha256(source.read_bytes()).hexdigest() != SHA256:
        raise SystemExit('请删除校验不通过的驱动包：' + str(source))
    with zipfile.ZipFile(source) as z:
        (folder / 'wintun.dll').write_bytes(z.read(f"wintun/bin/{target['goarch']}/wintun.dll"))
        (folder / 'Wintun-LICENSE.txt').write_bytes(z.read('wintun/LICENSE.txt'))


def check_pe(path, expected_machine):
    with path.open('rb') as stream:
        header = stream.read(64)
        if len(header) < 64 or header[:2] != b'MZ':
            raise SystemExit('Invalid Windows executable: ' + str(path))
        stream.seek(struct.unpack_from('<I', header, 60)[0])
        pe = stream.read(6)
    if len(pe) != 6 or pe[:4] != b'PE\0\0':
        raise SystemExit('Invalid Windows executable: ' + str(path))
    machine, = struct.unpack_from('<H', pe, 4)
    if machine != expected_machine:
        raise SystemExit(
            f'Expected PE machine 0x{expected_machine:04X}, '
            f'got 0x{machine:04X}: {path}'
        )


def licenses(folder, target, assets_path):
    assets = json.loads(assets_path.read_text(encoding='utf-8'))
    packs = [Path(s) for s in assets['packageFolders']]
    runtime = json.loads((folder / 'LanBridgeVPN.runtimeconfig.json').read_text(encoding='utf-8'))
    frameworks = {item['name'].lower(): item['version'] for item in runtime['runtimeOptions']['includedFrameworks']}
    for kind in ['netcore', 'windowsdesktop']:
        framework = f'microsoft.{kind}.app'
        package = f"{framework}.runtime.{target['rid']}/{frameworks[framework]}"
        pack = next((base / package for base in packs if (base / package).is_dir()), None)
        if pack is None:
            raise SystemExit(f'缺少 .NET 运行时包 {package}，请先执行 dotnet restore。')
        for file in pack.iterdir():
            if file.name.upper().startswith(('LICENSE', 'THIRD-PARTY-NOTICES')):
                shutil.copy2(file, folder / (kind + '-' + file.name))
    for license_file in (LICENSE, LICENSES):
        shutil.copy2(license_file, folder)
    archive_source(folder/'Source.zip', windows=True)


def publish_target(target_name, release, makensis, go):
    target = TARGETS[target_name]
    arch_cache = CACHE / target_name
    arch_cache.mkdir(exist_ok=True, parents=True)
    env = dict(
        os.environ,
        GOOS='windows',
        GOARCH=target['goarch'],
        CGO_ENABLED='0',
        GOTOOLCHAIN='local',
        GOWORK='off',
        GOPROXY='off',
    )
    image = f'LanBridgeVPN-{release.version}-Windows-{target["label"]}-Setup.exe'
    with tempfile.TemporaryDirectory(dir=arch_cache) as tmp:
        folder = Path(tmp)/'app'
        folder.mkdir()
        driver(folder, target)
        run(
            go, 'build', '-mod=vendor', '-trimpath', '-buildvcs=false',
            '-ldflags=-s -w', '-o', folder/'LanBridgeService.exe', './cmd/lanbridge',
            cwd=NETWORK, env=env,
        )
        intermediate = arch_cache / 'obj'
        output = arch_cache / 'bin'
        run(
            'dotnet', 'publish', WINDOWS/'app/LanBridgeVPN.csproj', '-c', 'Release',
            '-r', target['rid'], '--self-contained', 'true', '-o', folder,
            '-p:BaseIntermediateOutputPath=' + str(intermediate) + os.sep,
            '-p:BaseOutputPath=' + str(output) + os.sep,
            '-p:Version=' + release.version,
            '-p:FileVersion=' + release.version + '.' + str(release.build_number),
        )
        runtime_target = json.loads((folder / 'LanBridgeVPN.deps.json').read_text(encoding='utf-8'))[
            'runtimeTarget'
        ]['name']
        if not runtime_target.endswith('/' + target['rid']):
            raise SystemExit(
                f'应用依赖目标不匹配：需要 {target["rid"]}，实际为 {runtime_target}'
            )
        licenses(folder, target, intermediate / 'project.assets.json')
        native_files = [
            'LanBridgeService.exe',
            'LanBridgeVPN.exe',
            'wintun.dll',
            'coreclr.dll',
            'hostfxr.dll',
            'hostpolicy.dll',
            'wpfgfx_cor3.dll',
            'PresentationNative_cor3.dll',
        ]
        for name in native_files:
            check_pe(folder/name, target['machine'])
        for name in [
            'PresentationFramework.dll',
            'LanBridgeVPN.dll',
            'Source.zip',
        ]:
            if not (folder/name).is_file():
                raise SystemExit('Missing: ' + str(folder/name))
        print(f"已核对 {target['rid']} 依赖和 {len(native_files)} 个原生组件，正在打包…", flush=True)
        dest = Path(tmp)/image
        switch = '/' if os.name == 'nt' else '-'
        run(
            makensis, switch+'V2', switch+'INPUTCHARSET', 'UTF8',
            switch+'DVERSION='+release.version,
            switch+'DBUILD='+str(release.build_number),
            switch+'DARCH='+target_name,
            switch+'DPREPARE_EXE='+str(folder / 'LanBridgeService.exe'),
            switch+'DPAYLOAD_FILES='+str(folder / '*'),
            switch+'DOUTPUT='+str(dest),
            'Setup.nsi', cwd=WINDOWS,
        )
        check_pe(dest, 0x014C)  # The NSIS bootstrapper is x86 and runs under emulation.
        dest.replace(DIST/image)
        print(f'Windows {target["label"]}: ' + str(DIST/image), flush=True)


def build(release, arches, test):
    go = mac_tools(release) if platform.system() == 'Darwin' else os.getenv('LANBRIDGE_GO', 'go')
    if not shutil.which('dotnet'):
        raise SystemExit('请安装 .NET 10 SDK，并将 dotnet 加入 PATH。')
    makensis = shutil.which('makensis') or os.path.join(os.getenv('ProgramFiles(x86)', ''), 'NSIS', 'makensis.exe')
    if arches and not Path(makensis).is_file():
        raise SystemExit('请安装 NSIS 3，并将 makensis 加入 PATH。')
    CACHE.mkdir(exist_ok=True, parents=True)
    if test:
        native = dict(
            os.environ, CGO_ENABLED='0', GOTOOLCHAIN='local',
            GOWORK='off', GOPROXY='off',
        )
        run(go, 'test', '-mod=vendor', '-buildvcs=false', './cmd/lanbridge', './internal/nic', './internal/engine', './internal/l2', './internal/config', './internal/proto', cwd=NETWORK, env=native)
        helper = CACHE / ('lanbridge.exe' if os.name == 'nt' else 'lanbridge')
        run(go, 'build', '-mod=vendor', '-buildvcs=false', '-o', helper, './cmd/lanbridge', cwd=NETWORK, env=native)
        runner = ['dotnet', 'run', '--project', WINDOWS/'tests/Tests.csproj', '-c', 'Release', '--']
        run(*runner, INTEROP, CACHE)
        if platform.system() == 'Darwin' and platform.machine() == 'arm64':
            sources = ['profiles/Profile.swift', 'profiles/ProfileArchive.swift', 'profiles/ProfileValidation.swift',
                       'connection/HelperRequest.swift', 'connection/VPNHelper.swift', 'connection/HelperEvent.swift',
                       'connection/ConnectionState.swift', 'application/Product.swift']
            run('xcrun', '--sdk', 'macosx', 'swiftc', '-target', 'arm64-apple-macosx'+release.minimum_macos,
                *[SOURCES/s for s in sources], INTEROP/'main.swift', '-o', CACHE/'interop')
            run(CACHE/'interop', INTEROP/'profile-v3.json', CACHE/'windows-roundtrip.json', CACHE/'swift-roundtrip.json')
            run(*runner, INTEROP, CACHE, CACHE/'swift-roundtrip.json')
    for target_name in arches:
        publish_target(target_name, release, makensis, go)
    if arches:
        stage_example(DIST)

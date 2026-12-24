"""Select and verify the Go toolchain, then compile both executables."""
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess
import tempfile

from .project import ARCHES, BUILD, CONFIG, GUI, HELPER, NETWORK, SWIFT


def checked(*args, **kwargs):
    return subprocess.run(args, check=True, **kwargs)


def go_env(arch, release):
    env = dict(os.environ, GOOS='darwin', GOARCH=ARCHES[arch], GOAMD64='v1',
               GOARM64='v8.0', CGO_ENABLED='0', GOPROXY='off', GOWORK='off',
               GOENV='off', GOTOOLCHAIN='local', GOTELEMETRY='off', GOFLAGS='',
               GOPATH=str(BUILD / 'gopath'), GOCACHE=str(BUILD / 'gocache'),
               MACOSX_DEPLOYMENT_TARGET=release.minimum_macos)
    env.pop('GOROOT', None)
    return env


def compiler(release):
    directive = re.search(r'^go ([0-9]+[.][0-9]+(?:[.][0-9]+)?)$',
                          (NETWORK / 'go.mod').read_text(), re.MULTILINE)
    if not directive:
        raise SystemExit(f'{NETWORK / "go.mod"} 缺少有效的 go 版本。')
    minimum = tuple(map(int, directive[1].split('.')))
    host = platform.machine()
    local = BUILD / 'toolchain' / ARCHES[host]
    cached = local / 'go/bin/go'
    for path in (os.getenv('LANBRIDGE_GO'), cached, shutil.which('go')):
        if not path or not Path(path).is_file():
            continue
        version = subprocess.check_output([path, 'version'], text=True, env=go_env(host, release))
        match = re.search(r'go(\d+)\.(\d+)\.(\d+)', version)
        if match and tuple(map(int, match.groups())) >= minimum:
            print(version.strip(), flush=True)
            return Path(path).resolve()
    spec = json.loads((CONFIG / 'toolchain.json').read_text())[ARCHES[host]]
    print('下载并校验本地编译器：' + spec['filename'], flush=True)
    local.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=local) as folder:
        archive = Path(folder) / 'go.tgz'
        for mirror in ('https://dl.google.com/go/', 'https://mirrors.aliyun.com/golang/'):
            result = subprocess.run(['/usr/bin/curl', '-q', '-fsSL', '--proto', '=https',
                                     '--connect-timeout', '7', '--max-time', '150', '-o',
                                     archive, mirror + spec['filename']])
            if result.returncode or hashlib.sha256(archive.read_bytes()).hexdigest() != spec['sha256']:
                continue
            checked('/usr/bin/tar', '-xzf', archive, '-C', folder)
            (Path(folder) / 'go').rename(local / 'go')
            return cached
    raise SystemExit(f'下载或校验失败，请用 LANBRIDGE_GO 指向 Go {directive[1]} 或更高版本的 go 文件。')


def compile_binaries(go, arch, mac, release):
    print('编译 Swift 界面及 Go 网络模块：' + arch, flush=True)
    checked('/usr/bin/xcrun', '--sdk', 'macosx', 'swiftc', '-O', '-whole-module-optimization',
            '-target', f'{arch}-apple-macosx{release.minimum_macos}', *SWIFT, '-o', mac / GUI)
    checked(go, 'build', '-mod=vendor', '-trimpath', '-buildvcs=false', '-ldflags=-s -w',
            '-o', mac / HELPER, './cmd/lanbridge', cwd=NETWORK, env=go_env(arch, release))

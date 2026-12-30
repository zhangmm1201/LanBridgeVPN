"""Compile the app and tests from the same Swift sources, with separate main.swift entry points."""
import json
import os
import shutil
import subprocess

from build_tools.project import ASSETS, HELPER, MACOS, NETWORK, SOURCES, SWIFT

TESTS = MACOS / 'tests'


def verify(go, env, mac, tmp, arch, min_os):
    launch = ['/usr/bin/arch', '-' + arch]
    if subprocess.run(launch + ['/usr/bin/true'], capture_output=True).returncode:
        raise SystemExit('当前 Mac 无法运行目标架构的测试：' + arch)
    print('测试 ' + arch, flush=True)
    subprocess.run([go, 'test', '-mod=vendor', '-trimpath', '-buildvcs=false',
                    './cmd/lanbridge', './internal/config', './internal/nic', './internal/engine', './internal/l2', './internal/proto'],
                   cwd=NETWORK, env=env, check=True)
    request = dict(server='test.example.org:443', hub='Demo', user='test', password='test',
                   intranet_networks=['10.0.0.0/8'], intranet_domains=['inside.example'])
    subprocess.run(launch + [mac / HELPER, 'validate'], input=json.dumps(request).encode(), check=True)
    folder = tmp / ('tests-' + arch)
    folder.mkdir()
    for asset in ('Dawn.png', 'Dusk.png'):
        shutil.copyfile(ASSETS / asset, folder / asset)
    (folder / 'real-helper').symlink_to(mac / HELPER)
    stub = folder / HELPER
    shutil.copyfile(TESTS / 'mock_helper.py', stub)
    stub.chmod(0o700)
    shared = [path for path in SWIFT if path != SOURCES / 'main.swift']
    for suite in ('profiles', 'menu'):
        entry = sorted((TESTS / suite).glob('*.swift'))
        program = folder / suite
        subprocess.run(['/usr/bin/xcrun', '--sdk', 'macosx', 'swiftc', '-whole-module-optimization', '-target',
                        f'{arch}-apple-macosx{min_os}', *shared, *entry, '-o', program], check=True)
        subprocess.run(launch + [program], env=dict(os.environ, LANBRIDGE_TEST_ARCH=arch),
                       timeout=75, check=True)

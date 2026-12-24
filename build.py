#!/usr/bin/env python3
"""构建岚桥 VPN 的 macOS 或 Windows 独立安装包。"""
import argparse
import platform

from build_tools.project import ARCHES, BUILD, DIST, WINDOWS, Release


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--platform', choices=['macos', 'windows'],
                        help='默认构建本机平台；Mac 上可指定 windows 交叉打包')
    parser.add_argument('--arch', choices=['arm64', 'x86_64', 'x64', 'all'],
                        help='macOS：arm64 / x86_64 / all；Windows：arm64 / x64 / all')
    tests = parser.add_mutually_exclusive_group()
    tests.add_argument('--test', action='store_true', help='打包并运行测试')
    tests.add_argument('--test-only', action='store_true', help='仅运行 Windows 宿主机测试')
    tests.add_argument('--source-only', action='store_true', help='仅生成两个平台的公开源码包')
    args = parser.parse_args()

    if args.source_only:
        if args.platform or args.arch:
            parser.error('--source-only 包含两个平台，不需要指定 --platform 或 --arch。')
        from build_tools.source import archive_source
        release = Release.read()
        DIST.mkdir(exist_ok=True)
        archive = DIST / f'LanBridgeVPN-{release.version}-Source.zip'
        archive_source(archive, windows=True)
        print('已生成：' + str(archive))
        return

    if not args.platform:
        args.platform = 'macos' if platform.system() == 'Darwin' else 'windows'
    if args.platform == 'macos':
        if platform.system() != 'Darwin' or platform.machine() not in ARCHES:
            parser.error('请在 Apple 芯片或 Intel Mac 上构建 macOS 版本。')
        if args.test_only:
            parser.error('--test-only 仅用于 Windows。')
        from build_tools import macos as target
        arches = ARCHES
        arch = args.arch or 'all'
    else:
        if not WINDOWS.is_dir():
            parser.error('当前源码包缺少 src/windows，请使用包含 Windows 的完整源码。')
        from build_tools import windows as target
        arches = target.TARGETS
        arch = args.arch or 'x64'

    if arch != 'all' and arch not in arches:
        parser.error(f"{args.platform} 不支持 {arch}，请选择 {', '.join(arches)} 或 all。")
    release = Release.read()
    BUILD.mkdir(parents=True, exist_ok=True)
    if not args.test_only:
        DIST.mkdir(exist_ok=True)
    selected = list(arches) if arch == 'all' else [arch]
    target.build(release, [] if args.test_only else selected, args.test or args.test_only)


if __name__ == '__main__':
    main()

"""按架构分别构建岚桥 VPN 的 macOS 拖拽安装镜像。"""
from pathlib import Path
import tempfile

from .bundle import bundle, stage_example
from .compiler import compiler, compile_binaries, go_env
from .dmg import create_dmg, verify_dmg
from .project import APP, DIST


def package(go, arch, output, test, release):
    with tempfile.TemporaryDirectory(dir=output) as directory:
        tmp = Path(directory)
        stage = tmp / 'installer'
        app = stage / APP
        mac = app / 'Contents/MacOS'
        mac.mkdir(parents=True)
        compile_binaries(go, arch, mac, release)
        bundle(app, release)
        image = tmp / release.image_name(arch)
        create_dmg(stage, image)
        if arch == 'arm64' or test:
            mac = verify_dmg(image, tmp, arch)
        else:
            print('Intel 仅打包，已跳过挂载和验证。', flush=True)
        if test:
            from src.macos.tests.run import verify
            verify(go, go_env(arch, release), mac, tmp, arch, release.minimum_macos)
        dest = output / image.name
        image.replace(dest)
    stage_example(output)
    print('已生成：' + str(dest), flush=True)


def build(release, arches, test):
    go = compiler(release)
    for arch in arches:
        package(go, arch, DIST, test, release)

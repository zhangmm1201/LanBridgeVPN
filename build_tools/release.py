"""Prepare a CI checkout or publish the complete set of versioned installers."""
import argparse
import hashlib
import json
import os
import subprocess
from dataclasses import replace

from .project import CONFIG, DIST, Release
from .source import public_example


def numbered(base, run):
    # Re-running a job keeps its original version; separate pushes never share a tag.
    major, minor, patch = map(int, base.version.split('.'))
    offset = run - base.base_run
    if offset < 0:
        raise SystemExit(f'Release 运行序号 {run} 早于配置的基准序号 {base.base_run}。')
    patch += offset
    build = base.build_number + offset
    if max(major, minor, patch, build) > 65534:
        raise SystemExit('版本号超出 Windows 文件版本范围。')
    return replace(base, version=f'{major}.{minor}.{patch}', build_number=build, base_run=run)


def prepare(release):
    target = CONFIG / 'release.json'
    data = json.loads(target.read_text(encoding='utf-8'))
    data.update(version=release.version, buildNumber=release.build_number, baseRun=release.base_run)
    target.write_text(json.dumps(data, indent=2) + '\n', encoding='utf-8')
    print(f'LanBridgeVPN {release.version} ({release.build_number})')


def assets(release):
    prefix = f'LanBridgeVPN-{release.version}-'
    names = [release.image_name(arch) for arch in ('arm64', 'x86_64')]
    names += [prefix + f'Windows-{arch}-Setup.exe' for arch in ('ARM64', 'x64')]
    names.append('example.json')
    paths = [DIST / name for name in names]
    for path in paths:
        if path.is_symlink() or not path.is_file() or path.stat().st_size == 0:
            raise SystemExit(f'发布文件缺失或无效：{path.name}')
        if path.name == 'example.json' and path.read_bytes() != public_example():
            raise SystemExit('发布的 example.json 必须与公开模板一致。')
    return paths


def update_manifest(tag, notes, files):
    # Keep the manifest format compatible with existing desktop clients.
    installers = []
    for path in files:
        if path.suffix not in ('.dmg', '.exe'):
            continue
        digest = hashlib.sha256()
        with path.open('rb') as stream:
            for chunk in iter(lambda: stream.read(1024 * 1024), b''):
                digest.update(chunk)
        installers.append({'name': path.name, 'state': 'uploaded', 'size': path.stat().st_size,
                           'digest': 'sha256:' + digest.hexdigest()})
    manifest = DIST / 'update.json'
    data = {'tag_name': tag, 'body': notes.read_text(encoding='utf-8').strip(), 'assets': installers}
    manifest.write_text(json.dumps(data, ensure_ascii=False) + '\n', encoding='utf-8')
    return manifest


def publish(release, notes):
    repo = os.environ['GITHUB_REPOSITORY']
    commit = os.environ['GITHUB_SHA']
    tag = 'v' + release.version
    files = assets(release)
    # Only the publish job has write access. A retry may follow a completed upload.
    output = subprocess.check_output(['gh', 'api', f'repos/{repo}/releases?per_page=100'])
    latest = True
    for prior in json.loads(output):
        if prior['tag_name'] == tag:
            if not prior['draft'] and prior['target_commitish'] == commit:
                print(f'{tag} 已发布，跳过重复上传。')
                return
            raise SystemExit(f'{tag} 已被占用，请在 Releases 中检查。')
        if not prior['draft'] and not prior['prerelease']:
            try:
                previous = tuple(map(int, prior['tag_name'].removeprefix('v').split('.')))
            except ValueError:
                continue
            if previous > tuple(map(int, release.version.split('.'))):
                latest = False
    files.append(update_manifest(tag, notes, files))
    subprocess.run(['gh', 'release', 'create', tag, '--repo', repo, '--target', commit,
                    '--title', f'岚桥 VPN {release.version}', '--notes-file', notes,
                    '--latest' if latest else '--latest=false', *files], check=True)


if __name__ == '__main__':
    parser = argparse.ArgumentParser()
    parser.add_argument('step', choices=['prepare', 'publish'])
    step = parser.parse_args().step
    if os.getenv('GITHUB_ACTIONS') != 'true' or os.getenv('GITHUB_REF') != 'refs/heads/main':
        raise SystemExit('仅供 GitHub Actions 的 main 发布任务使用。')
    notes = CONFIG / 'release-notes.md'
    text = notes.read_text(encoding='utf-8').strip()
    if not text or len(text) > 600:
        raise SystemExit('请在 config/release-notes.md 中填写 1–600 字的更新说明。')
    release = Release.read()
    if step == 'prepare':
        prepare(numbered(release, int(os.environ['GITHUB_RUN_NUMBER'])))
    else:
        publish(release, notes)

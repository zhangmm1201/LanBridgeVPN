"""The release manifest is data. Project paths and product identity stay stable."""
from dataclasses import dataclass
import json
import os
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]
BUILD = Path(os.environ.get('LANBRIDGE_BUILD_DIR', ROOT / '.build')).resolve()
DIST = ROOT / 'dist'
CONFIG = ROOT / 'config'
ASSETS = ROOT / 'assets'
LICENSE = ROOT / 'LICENSE'
LICENSES = ROOT / 'THIRD_PARTY_LICENSES.txt'
TOOLS = ROOT / 'build_tools'
SRC = ROOT / 'src'
MACOS = SRC / 'macos'
WINDOWS = SRC / 'windows'
SHARED = SRC / 'shared'
NETWORK = SHARED / 'network'
INTEROP = SHARED / 'interop'
SOURCES = MACOS / 'app'
SWIFT = sorted(SOURCES.rglob('*.swift'))
ARCHES = {'arm64': 'arm64', 'x86_64': 'amd64'}

# The Finder layout refers to the volume and app names. UserDefaults is scoped by bundle ID.
VOLUME = '岚桥 VPN'
APP = VOLUME + '.app'
GUI, HELPER = 'LanBridgeVPN', 'lanbridge'
BUNDLE_ID = 'local.lanbridge.vpn'


@dataclass(frozen=True)
class Release:
    version: str
    build_number: int
    minimum_macos: str
    base_run: int = 1

    @classmethod
    def read(cls, path=CONFIG / 'release.json'):
        try:
            data = json.loads(path.read_text(encoding='utf-8'))
        except (OSError, ValueError) as exc:
            raise SystemExit(f'无法读取 {path}: {exc}') from exc
        if not isinstance(data, dict) or set(data) - {'baseRun'} != {'version', 'buildNumber', 'minimumMacOS'}:
            raise SystemExit(f'{path} 需要 version、buildNumber 和 minimumMacOS，仅允许另填 baseRun。')
        for key in ('version', 'minimumMacOS'):
            if not isinstance(data[key], str) or not re.fullmatch(r'[0-9]+(?:\.[0-9]+){1,2}', data[key]):
                raise SystemExit(f'{path} 的 {key} 应为两段或三段数字，例如 14.0 或 0.9.2。')
        if type(data['buildNumber']) is not int or data['buildNumber'] <= 0:
            raise SystemExit(f'{path} 的 buildNumber 应为正整数。')
        base_run = data.get('baseRun', 1)
        if type(base_run) is not int or base_run <= 0:
            raise SystemExit(f'{path} 的 baseRun 应为正整数。')
        return cls(data['version'], data['buildNumber'], data['minimumMacOS'], base_run)

    def image_name(self, arch):
        return f'{GUI}-{self.version}-macOS-{arch}.dmg'

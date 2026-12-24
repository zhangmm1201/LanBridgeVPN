"""Package application resources, metadata, corresponding source, and local signatures."""
import plistlib
import shutil
import subprocess

from .project import ASSETS, BUNDLE_ID, GUI, HELPER, LICENSE, LICENSES, VOLUME
from .source import archive_source, public_example


def stage_example(output):
    # Keep the editable template beside the installers, outside signed application files.
    data = public_example()
    try:
        with (output / 'example.json').open('xb') as target:
            target.write(data)
    except FileExistsError:
        pass  # A user may already have edited their copy.


def bundle(app, release):
    contents = app / 'Contents'
    res = contents / 'Resources'
    res.mkdir()
    for name in ['LanBridge.icns', 'Dawn.png', 'Dusk.png']:
        shutil.copyfile(ASSETS / name, res / name)
    for license_file in (LICENSE, LICENSES):
        shutil.copyfile(license_file, res / license_file.name)
    info = dict(CFBundleName=VOLUME, CFBundleDisplayName=VOLUME, CFBundleExecutable=GUI,
                CFBundleIdentifier=BUNDLE_ID, CFBundleIconFile='LanBridge.icns',
                CFBundleVersion=str(release.build_number), CFBundleShortVersionString=release.version,
                CFBundlePackageType='APPL', LSMinimumSystemVersion=release.minimum_macos,
                NSHighResolutionCapable=True, NSPrincipalClass='NSApplication',
                CFBundleDevelopmentRegion='zh_CN')
    (contents / 'Info.plist').write_bytes(plistlib.dumps(info))
    archive_source(res / 'Source.zip', windows=False)
    for target in (contents / 'MacOS' / HELPER, app):
        subprocess.run(['/usr/bin/codesign', '--force', '--sign', '-', '--timestamp=none', target], check=True)

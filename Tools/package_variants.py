#!/usr/bin/env python3
"""Package verified universal and architecture-specific disk images on macOS."""
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / 'dist/CatCursor.app'
VERSION = os.environ.get('CC_VERSION', '2.1.5')


def run(*args, **kwargs):
    subprocess.run([str(a) for a in args], check=True, **kwargs)


def package(variant, app):
    with (ROOT / f'build/package-{variant}-{VERSION}.txt').open('w') as log:
        run(
            'bash',
            ROOT / 'Scripts/package-dmg.sh',
            env={**os.environ, 'CC_VERSION': VERSION, 'CC_PACKAGE_VARIANT': variant, 'CC_PACKAGE_APP': str(app)},
            stdout=log,
            stderr=subprocess.STDOUT,
        )
    print('PASS', variant, flush=True)


if __name__ == '__main__':
    package('Universal', SOURCE)
    # Stage outside synchronization folders so Finder metadata cannot race signing.
    with tempfile.TemporaryDirectory(prefix='catcursor-variants-') as temp:
        for variant, arch, minimum in [('AppleSilicon', 'arm64', '11.0'), ('Intel', 'x86_64', '10.15')]:
            app = Path(temp) / variant / 'CatCursor.app'
            app.parent.mkdir()
            run('ditto', '--norsrc', '--noextattr', SOURCE, app)
            binary = app / 'Contents/MacOS/CatCursor'
            run('lipo', SOURCE / 'Contents/MacOS/CatCursor', '-thin', arch, '-output', binary)
            run('strip', '-S', '-x', binary)
            info = app / 'Contents/Info.plist'
            settings = plistlib.loads(info.read_bytes())
            settings['LSMinimumSystemVersion'] = minimum
            info.write_bytes(plistlib.dumps(settings))
            run('xattr', '-cr', app)
            run('codesign', '--force', '--sign', '-', '--timestamp=none', app)
            run('codesign', '--verify', '--strict', app)
            package(variant, app)

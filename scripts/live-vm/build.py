#!/usr/bin/env python3
"""Compile the live kit for the guest: driver, fixture apps and the UI probes of one source tree.

Run it under the host's build lock, in one job:
    eyebuild run live-kit -- python3 -B scripts/live-vm/build.py --probe-source MacPilot --out DIR
Nothing is launched.
"""
import argparse
import plistlib
import shutil
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent


def swiftc(*arguments):
    print('swiftc', *[Path(a).name if isinstance(a, Path) else a for a in arguments], flush=True)
    subprocess.run(['swiftc', *map(str, arguments)], check=True)


def bundle(folder, name, identifier, executable=None, title=None):
    contents = folder / 'Contents'
    target = contents / 'MacOS' / (executable or name)
    target.parent.mkdir(parents=True, exist_ok=True)
    (contents / 'Info.plist').write_bytes(plistlib.dumps(dict(
        CFBundleIdentifier=identifier, CFBundleExecutable=target.name, CFBundleName=title or name,
        CFBundlePackageType='APPL', LSUIElement=title is not None)))
    return target


def sign(path):
    subprocess.run(['codesign', '-f', '-s', '-', str(path)], check=True)


def probes(source, out):
    tests = source / 'mac-computer-use/tests'
    scripts = source / 'mac-computer-use/skills/mac-computer-use/scripts'
    sys.path.insert(0, str(tests))
    from native_check_support import isolated_main
    product = scripts / 'mac-cu-src'
    selfcheck = tests / 'native-selfcheck-entry.swift'

    swiftc('-parse-as-library',
           *[product / name for name in ('MacLimits.swift', 'Recovery.swift', 'TutorModel.swift', 'TutorLayout.swift', 'TutorOverlay.swift',
                                         'Support.swift', 'SecurityBroker.swift') if (product / name).exists()],
           selfcheck, tests / 'tutor-ui-selfcheck.swift', '-o', out / 'tutor-ui')

    for folder, name, start, extra in (
            ('desktop-e2e', 'DesktopFixtureKit', 'checkDesktopE2E()', ('check.swift',)),
            ('status-item-popover', 'MenuProbeKit', 'checkStatusPopover()', ('check.swift', 'chain.swift', 'connection.swift'))):
        here, target = tests / folder, out / folder
        identifier = 'local.macpilot.' + name.lower()
        fixture = bundle(target / 'Fixture.app', name, identifier, title='Fixture')
        swiftc('-parse-as-library', here / 'fixture.swift', selfcheck, '-o', fixture)
        sign(target / 'Fixture.app')
        probe = bundle(target / 'Probe.app', name, identifier + '.probe', executable='DesktopProbe', title='Desktop Check Origin')
        entry = target / 'main.swift'
        entry.write_text(isolated_main((product / 'main.swift').read_text(), start))
        swiftc(*sorted(p for p in product.glob('*.swift') if p.name != 'main.swift'), entry,
               *[here / n for n in extra], '-o', probe)
        entry.unlink()
        sign(target / 'Probe.app')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--out', type=Path, required=True)
    parser.add_argument('--probe-source', type=Path, help='The folder that holds mac-computer-use/. Without it step 1 does not run.')
    parser.add_argument('--skip-probes', action='store_true', help='Keep the probes that are already in --out.')
    args = parser.parse_args()
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)

    fixture = out / 'fixture-binary'
    swiftc('-swift-version', '5', HERE / 'fixture/Fixture.swift', '-o', fixture)
    for name, identifier in (('KitX', 'dev.gesturehub.livekit.x'), ('KitY', 'dev.gesturehub.livekit.y')):
        app = out / 'fixtures' / (name + '.app')
        shutil.rmtree(app, ignore_errors=True)
        shutil.copy2(fixture, bundle(app, name, identifier))
        sign(app)
    fixture.unlink()

    swiftc('-swift-version', '5', *sorted((HERE / 'driver').glob('*.swift')), '-o', out / 'driver')
    sign(out / 'driver')
    shutil.copytree(HERE / 'web', out / 'web', dirs_exist_ok=True)

    if args.probe_source and not args.skip_probes:
        shutil.rmtree(out / 'probes', ignore_errors=True)
        (out / 'probes').mkdir()
        probes(args.probe_source.resolve(), out / 'probes')
    print('PASS built', out)


if __name__ == '__main__':
    main()

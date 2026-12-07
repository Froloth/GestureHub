"""Build and ad-hoc sign the arm64 Simulator resident helper next to a copy of these resources.

Usage: xcrun python3 -I -B build_resident.py DESTINATION

DESTINATION must not exist. The result is a complete `view-capture` directory with
`gesturehub-resident-v2.dylib` and `resident-build.json`. Nothing is launched or installed, and no
Simulator is booted. The capture helper refuses to run until this manifest and image exist and match.
"""
import hashlib, json, re, shutil, subprocess, sys
from pathlib import Path

IMAGE, TARGET = 'gesturehub-resident-v2.dylib', 'arm64-apple-ios17.0-simulator'

def build(destination):
    root, dest = Path(__file__).resolve().parent, Path(destination)
    shutil.copytree(root, dest, ignore=shutil.ignore_patterns('__pycache__', '*.pyc', IMAGE, 'resident-build.json'))
    out = lambda *a: subprocess.check_output(list(a), text=True, stderr=subprocess.PIPE, timeout=15).strip()
    xcrun = lambda *a: out('/usr/bin/xcrun', *a)
    sha = lambda p: hashlib.sha256(Path(p).read_bytes()).hexdigest()
    developer = Path(out('/usr/bin/xcode-select', '-p')).resolve()
    sdk = Path(xcrun('--sdk', 'iphonesimulator', '--show-sdk-path')).resolve()
    clang, swift = Path(xcrun('--find', 'clang++')).resolve(), Path(xcrun('--find', 'swiftc'))
    image, bridge, resident = dest / IMAGE, dest / 'SwiftUIBridge.o', dest / 'resident.o'
    common = ['-target', TARGET, '-sdk', str(sdk), '-parse-as-library']
    swift_cmd = [str(swift), *common, '-module-name', 'GHViewInspectorResidentBridge', '-emit-object',
                 '-emit-objc-header-path', str(dest / 'SwiftUIBridge-Swift.h'), str(dest / 'SwiftUIBridge.swift'), '-o', str(bridge)]
    clang_cmd = [str(clang), '-std=c++17', '-target', TARGET, '-isysroot', str(sdk), '-fno-objc-arc', '-fobjc-exceptions',
                 '-fexceptions', '-fmodules', '-fcxx-modules', '-fblocks', '-Wall', '-Wextra', '-Werror',
                 '-Wno-deprecated-declarations', '-I', str(dest), '-c', str(dest / 'resident.mm'), '-o', str(resident)]
    link_cmd = [str(swift), *common, '-emit-library', str(bridge), str(resident), '-framework', 'UIKit', '-framework',
                'SwiftUI', '-lc++', '-Xlinker', '-install_name', '-Xlinker', '@rpath/' + IMAGE, '-o', str(image)]
    for cmd, timeout in ((swift_cmd, 90), (clang_cmd, 90), (link_cmd, 90),
                         (['/usr/bin/codesign', '--force', '--sign', '-', str(image)], 15),
                         (['/usr/bin/codesign', '--verify', '--strict', str(image)], 15)):
        subprocess.run(cmd, check=True, timeout=timeout)
    bridge.unlink(); resident.unlink()
    uuid = re.search(r'UUID: ([A-F0-9-]{36})', xcrun('dwarfdump', '--uuid', str(image)))[1]
    fw = developer.parent / 'SharedFrameworks/LLDB.framework'
    swiftui_if = sdk / 'System/Library/Frameworks/SwiftUI.framework/Modules/SwiftUI.swiftmodule/arm64-apple-ios-simulator.swiftinterface'
    manifest = {
        'abi': 2, 'image': image.name, 'uuid': uuid, 'sha256': sha(image),
        'architecture': xcrun('lipo', '-archs', str(image)), 'xcodeVersion': out('/usr/bin/xcodebuild', '-version'),
        'developer': str(developer), 'sdk': str(sdk), 'sdkSHA256': sha(sdk / 'SDKSettings.json'),
        'lldbSHA256': sha((fw / 'LLDB').resolve()), 'debugserverSHA256': sha((fw / 'Resources/debugserver').resolve()),
        'swiftCompilerSHA256': sha(swift), 'swiftVersion': out(str(swift), '--version'),
        'swiftCommand': swift_cmd, 'linkCommand': link_cmd, 'swiftInterfaceSHA256': sha(swiftui_if),
        'compilerSHA256': sha(clang), 'command': clang_cmd, 'signature': 'verified ad-hoc Simulator image',
        'sources': {p.name: sha(p) for p in dest.iterdir() if p.is_file() and p.name != IMAGE},
    }
    if manifest['architecture'] != 'arm64': raise RuntimeError('Resident architecture mismatch')
    (dest / 'resident-build.json').write_text(json.dumps(manifest, indent=2) + '\n')
    return manifest

if __name__ == '__main__':
    if len(sys.argv) != 2: raise SystemExit(64)
    built = build(sys.argv[1])
    print(json.dumps({'status': 'success', 'image': built['image'], 'uuid': built['uuid'], 'sha256': built['sha256']}))

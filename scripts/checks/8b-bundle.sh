#!/bin/bash
# Stage 8b: contents of both built apps. Needs scripts/build-app.sh and scripts/build-app.sh --dev.
# All tests that change something work on a copy. Opens no window, installs nothing.
# Each check also runs on a planted defect and must fail there.
set -euo pipefail

STAGE=${1:-8b}
[[ "$STAGE" == 8b ]] || exit 0
: "${UNIFIED_BASELINE:?set UNIFIED_BASELINE to the frozen reference directory}"
unset PYTHONDONTWRITEBYTECODE PYTHONPYCACHEPREFIX
ROOT=$(cd "$(dirname "$0")/../.." && pwd -P)
cd "$ROOT"
# Without a template mktemp ignores TMPDIR.
TMP=$(cd "$(mktemp -d "${TMPDIR:-/tmp}/8b.XXXXXXXX")" && pwd -P)
trap 'chmod -R u+w "$TMP"; rm -rf "$TMP"' EXIT
fail() { echo "FAIL 8b-bundle: $*" >&2; exit 1; }

apps=("$ROOT/build/GestureHub.app" "$ROOT/build/dev/GestureHub.app")
for app in "${apps[@]}"; do
  [[ -d "$app" ]] || fail "missing $app; run scripts/build-app.sh and scripts/build-app.sh --dev"
done

echo "▸ File list, copies and signature"
for app in "${apps[@]}"; do
  scripts/build-app.sh --check-files "$app" || fail "file list of $app"
  codesign --verify --strict --deep "$app" || fail "signature of $app"
  while read -r source target; do
    cmp "$source" "$app/Contents/Resources/$target" || fail "$target is not a copy of $source; build again"
  done < <(sed -n '/^COPIES=(/,/^)/s/^  "\(.*\)"$/\1/p' scripts/build-app.sh)
  for script in install-extension.command chromium/provision-chromium.py chromium/chromium_runtime.py PhysicalRunner/prepare.py gesturectl-remote; do
    [[ -x "$app/Contents/Resources/$script" ]] || fail "$script is not executable in $app"
  done
done
copy="$TMP/GestureHub.app"
cp -R "${apps[0]}" "$copy"
res="$copy/Contents/Resources"
must_name() {
  if scripts/build-app.sh --check-files "$copy" > "$TMP/log" 2>&1; then fail "the file list accepts: $1"; fi
  grep -Fxq "  $1" "$TMP/log" || fail "the file list does not name: $1"
}
touch "$res/chromium/extra.py"; must_name "not in the list: Resources/chromium/extra.py"; rm "$res/chromium/extra.py"
mv "$res/mac-pilot-NOTICE.md" "$TMP/away"; must_name "missing: Resources/mac-pilot-NOTICE.md"; mv "$TMP/away" "$res/mac-pilot-NOTICE.md"
echo "  ok: both apps equal the list; an extra and a missing file are named"

echo "▸ Contents/MacOS holds only the four known programs"
# The file list can be edited; this set stays. build-app.sh says why no other program belongs there.
four_programs() { [[ "$(cd "$1/Contents/MacOS" && LC_ALL=C ls -A | tr '\n' ' ')" == "GestureHub browserctl gesturectl mac-cu " ]]; }
for app in "${apps[@]}"; do
  four_programs "$app" || fail "Contents/MacOS of $app holds another set of programs"
done
touch "$copy/Contents/MacOS/another"
if four_programs "$copy"; then fail "a fifth program in Contents/MacOS passes"; fi
rm "$copy/Contents/MacOS/another"
echo "  ok: both apps hold the four; a fifth is refused"

echo "▸ Resource bundles and Info.plist against the sources"
# An app from an older checkout has the same file names. --dev changes two keys of Info.plist.
cat > "$TMP/plist.py" <<'PY'
import plistlib
import sys
from pathlib import Path

source, built = (plistlib.loads(Path(path).read_bytes()) for path in sys.argv[1:3])
if sys.argv[3:] == ["dev"]:
    source |= {"CFBundleIdentifier": "dev.gesturehub.GestureHub.dev", "CFBundleDisplayName": "GestureHub Dev"}
different = sorted(key for key in source.keys() | built.keys() if source.get(key) != built.get(key))
if different:
    sys.exit("Info.plist differs from Resources/Info.plist: " + ", ".join(different))
PY
# The rule of build-app.sh: a Resources folder counts when it holds a file.
resource_folders=()
for folder in Sources/*/Resources; do
  files=$(find "$folder" -type f ! -name .DS_Store ! -name '*.pyc')
  [[ -z "$files" ]] || resource_folders+=("$folder")
done
(( ${#resource_folders[@]} )) || fail "no resources in Sources"
from_sources() { # app [dev]
  local folder target
  for folder in "${resource_folders[@]}"; do
    target=$(basename "$(dirname "$folder")")
    diff -rq -x .DS_Store -x '*.pyc' -x __pycache__ "$folder" "$1/Contents/Resources/GestureHub_$target.bundle/Contents/Resources" || return 1
  done
  python3 -B "$TMP/plist.py" Resources/Info.plist "$1/Contents/Info.plist" ${2:-}
}
from_sources "${apps[0]}" || fail "${apps[0]} is not from these sources; build again"
from_sources "${apps[1]}" dev || fail "${apps[1]} is not from these sources; build again"
must_differ() { # file, text in the error
  if from_sources "$copy" > "$TMP/log" 2>&1; then fail "a changed $1 was accepted"; fi
  grep -Fq "$2" "$TMP/log" || fail "a changed $1 gives another error: $(cat "$TMP/log")"
  mv "$TMP/away" "$1"
}
for folder in "${resource_folders[@]}"; do
  bundle="$res/GestureHub_$(basename "$(dirname "$folder")").bundle/Contents/Resources"
  file=$(find "$bundle" -type f | head -1)
  cp -p "$file" "$TMP/away"; echo >> "$file"; must_differ "$file" "$file differ"
done
file="$copy/Contents/Info.plist"
cp -p "$file" "$TMP/away"; plutil -replace CFBundleShortVersionString -string 0.0.1 "$file"; must_differ "$file" ": CFBundleShortVersionString"
cp -p "$file" "$TMP/away"; cp "${apps[1]}/Contents/Info.plist" "$file"; must_differ "$file" ": CFBundleDisplayName, CFBundleIdentifier"
from_sources "$copy" || fail "the restored copy"
echo "  ok: both apps have the content of the sources; a changed file in each bundle and a changed Info.plist are refused"

echo "▸ Files against the baseline app"
files() { (cd "$1/Contents" && find . ! -type d | sed 's|^\./||' | LC_ALL=C sort); }
# The package has one name now; three resource bundles are therefore named after it.
files "$UNIFIED_BASELINE/src/GestureHub/build/GestureHub.app" \
  | sed -E 's/(GestureKit|GestureStageKit)_([A-Za-z]+)\.bundle/GestureHub_\2.bundle/' | LC_ALL=C sort > "$TMP/baseline-files"
files "${apps[0]}" > "$TMP/files"
lost=$(LC_ALL=C comm -23 "$TMP/baseline-files" "$TMP/files")
[[ -z "$lost" ]] || fail "files of the baseline app are missing: $lost"
LC_ALL=C comm -13 "$TMP/baseline-files" "$TMP/files" | sed 's/^/  added: /'

echo "▸ Colors and icon from the main bundle, light and dark"
cat > "$TMP/main.swift" <<'SWIFT'
// Runs as Contents/MacOS/asset-probe of a copy of the app, so Bundle.main is that app. No window, no NSApplication.
import AppKit

print("bundle\t\(Bundle.main.bundlePath)")
for (label, name) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
    NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
        for color in CommandLine.arguments.dropFirst() {
            guard let value = NSColor(named: color, bundle: .main)?.usingColorSpace(.sRGB) else {
                print("color\t\(color)\t\(label)\tmissing")
                continue
            }
            let parts = [value.redComponent, value.greenComponent, value.blueComponent, value.alphaComponent]
            print("color\t\(color)\t\(label)\t" + parts.map { String(format: "%.4f", Double($0)) }.joined(separator: " "))
        }
        let side = 128
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        var opaque = 0
        if let icon = Bundle.main.image(forResource: "AppIcon") {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            icon.draw(in: NSRect(x: 0, y: 0, width: side, height: side))
            NSGraphicsContext.restoreGraphicsState()
            for x in 0..<side { for y in 0..<side where bitmap.colorAt(x: x, y: y)!.alphaComponent > 0.5 { opaque += 1 } }
        }
        print("icon\tAppIcon\t\(label)\t\(opaque)")
    }
}
SWIFT
xcrun swiftc -module-cache-path "$TMP/modules" "$TMP/main.swift" -o "$TMP/asset-probe"
catalog=$(sed -n 's|^COLOR_CATALOG="$ROOT/\(.*\)"$|\1|p' scripts/build-app.sh)
cat > "$TMP/assets.py" <<'PY'
"""Compare what the app resolves with DesignTokens.swift (names) and the color catalog (values)."""
import json
import re
import subprocess
import sys
from pathlib import Path

catalog, app, probe = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])
names = re.findall(r'Color\("(DW\w+)", bundle: \.main\)', (catalog.parent / "DesignTokens.swift").read_text())
assert len(names) == len(set(names)) == 12, f"DesignTokens.swift names {len(names)} colors"
target = app / "Contents/MacOS/asset-probe"
target.write_bytes(probe.read_bytes())
target.chmod(0o755)
lines = subprocess.run([target, *names], check=True, capture_output=True, text=True).stdout.splitlines()
target.unlink()
found = {tuple(line.split("\t")[:3]): line.split("\t")[3] for line in lines[1:]}
errors = []
if Path(lines[0].split("\t")[1]).resolve() != app.resolve():
    errors.append("the probe did not run from the main bundle of the app")
for name in names:
    for entry in json.loads((catalog / f"{name}.colorset/Contents.json").read_text())["colors"]:
        look = {a["appearance"]: a["value"] for a in entry.get("appearances", [])}
        if "contrast" in look:
            continue
        look = look.get("luminosity", "light")
        part = entry["color"]["components"]
        value = found[("color", name, look)]
        if value == "missing":
            errors.append(f"{name} {look}: missing")
        elif any(abs(float(a) - float(part[k])) > 0.003 for a, k in zip(value.split(), ("red", "green", "blue", "alpha"))):
            errors.append(f"{name} {look}: {value}, expected {part}")
for look in ("light", "dark"):
    if int(found[("icon", "AppIcon", look)]) < 128 * 128 // 4:
        errors.append(f"AppIcon {look}: empty")
info = json.loads(subprocess.check_output(["xcrun", "assetutil", "--info", app / "Contents/Resources/Assets.car"]))
stacks = {item.get("Appearance") for item in info if item.get("Name") == "AppIcon" and item.get("AssetType") == "IconImageStack"}
for look in ("NSAppearanceNameAqua", "NSAppearanceNameDarkAqua"):
    if look not in stacks:
        errors.append(f"AppIcon has no {look} variant")
if errors:
    sys.exit("\n".join(errors))
print(f"  ok: {len(names)} colors with the catalog values and AppIcon, light and dark")
PY
assets() { python3 -B "$TMP/assets.py" "$catalog" "$copy" "$TMP/asset-probe"; }
assets || fail "assets of the app"
# Planted: the catalog without one color, and the asset file of an app with the icon only (a second actool call).
mv "$res/Assets.car" "$TMP/Assets.car"
cp -R "$catalog" "$TMP/planted.xcassets"
rm -r "$TMP/planted.xcassets/DWCanvas.colorset"
mkdir "$TMP/planted"
xcrun actool Resources/AppIcon.icon "$TMP/planted.xcassets" --compile "$TMP/planted" --platform macosx --target-device mac \
  --minimum-deployment-target 26.0 --app-icon AppIcon --output-partial-info-plist "$TMP/planted.plist" > /dev/null
cp "$TMP/planted/Assets.car" "$res/Assets.car"
if assets 2> "$TMP/log"; then fail "a missing color was accepted"; fi
[[ "$(cat "$TMP/log")" == $'DWCanvas light: missing\nDWCanvas dark: missing' ]] || { cat "$TMP/log" >&2; fail "one missing color gives other errors"; }
cp "$UNIFIED_BASELINE/src/GestureHub/build/GestureHub.app/Contents/Resources/Assets.car" "$res/Assets.car"
if assets 2> "$TMP/log"; then fail "an asset file without colors was accepted"; fi
[[ "$(grep -c ': missing$' "$TMP/log")" == 24 ]] || fail "an asset file without colors gives other errors"
mv "$TMP/Assets.car" "$res/Assets.car"
echo "  ok: one missing color and an asset file with the icon only are refused"

echo "▸ install-extension.command --dry-run"
mkdir "$TMP/chrome"
installer() { "$1/Contents/Resources/install-extension.command" --dry-run --chrome-dir "$TMP/chrome" "${@:2}" 2>&1; }
for app in "${apps[@]}" "$copy"; do
  out=$(installer "$app" --extension-dir "$TMP/extension") || fail "the installer of $app: $out"
  grep -Fq "(path $app/Contents/MacOS/browserctl, allowed origin chrome-extension://" <<< "$out" || fail "the installer names another executable: $out"
  grep -Fxq "Would copy $app/Contents/Resources/chrome-extension to $TMP/extension" <<< "$out" || fail "the installer copies another folder: $out"
done
[[ -z "$(ls -A "$TMP/chrome")" && ! -e "$TMP/extension" ]] || fail "the dry run wrote files"
if installer "$copy" --extension-dir "$res/inside" > /dev/null; then fail "the installer accepts a folder inside the app"; fi
for part in MacOS/browserctl Resources/chrome-extension; do
  mv "$copy/Contents/$part" "$TMP/away"
  if out=$(installer "$copy" --extension-dir "$TMP/extension"); then fail "the installer passes without $part"; fi
  grep -Fq "$copy/Contents/$part" <<< "$out" || fail "the installer does not name $part: $out"
  mv "$TMP/away" "$copy/Contents/$part"
done
echo "  ok: it names the browserctl link of its own app; it fails without the link and without the extension folder"

echo "▸ Chromium scripts from a writable copy"
cat > "$TMP/digest.py" <<'PY'
import hashlib
import os
import sys
from pathlib import Path

for path in sorted(Path(sys.argv[1]).rglob("*")):
    data = os.readlink(path).encode() if path.is_symlink() else path.read_bytes() if path.is_file() else b"folder"
    print(path.relative_to(sys.argv[1]), oct(path.lstat().st_mode), hashlib.sha256(data).hexdigest())
PY
digest() { python3 -B "$TMP/digest.py" "$copy"; }
digest > "$TMP/before"
provision="$res/chromium/provision-chromium.py"
python3 "$provision" --help | grep -q -- --sha256 || fail "provision-chromium.py --help"
mkdir "$TMP/zip"
echo test > "$TMP/zip/other.txt"
(cd "$TMP/zip" && /usr/bin/zip -q "$TMP/archive.zip" other.txt)
provision_with() {
  if python3 "$provision" "$TMP/archive.zip" --root "$TMP/runtimes" --version 1.2.3.4 --sha256 "$1" > "$TMP/log" 2>&1; then
    fail "provision-chromium.py accepted a test archive"
  fi
}
provision_with "$(printf '0%.0s' {1..64})"
grep -Fxq "Chromium provisioning failed: archive SHA-256 mismatch" "$TMP/log" || fail "a wrong checksum gives another error: $(cat "$TMP/log")"
provision_with "$(shasum -a 256 "$TMP/archive.zip" | cut -d' ' -f1)"
grep -Fxq "Chromium provisioning failed: invalid archive path" "$TMP/log" || fail "the right checksum does not pass the checksum step: $(cat "$TMP/log")"
[[ -z "$(ls -A "$TMP/runtimes")" ]] || fail "a refused archive left files"
echo "  ok: provision-chromium.py --help; a wrong checksum is refused, the right one reaches the next step"
runtime="$res/chromium/chromium_runtime.py"
"$runtime" --help | grep -q -- --update || fail "chromium_runtime.py --help"
code=0
"$runtime" > "$TMP/log" 2>&1 || code=$?
[[ "$code" == 64 ]] && grep -q -- --update "$TMP/log" || fail "chromium_runtime.py without an option: $code"
if HOME="$TMP/nothing" "$runtime" --update > "$TMP/log" 2>&1; then fail "chromium_runtime.py updates a folder without an installation"; fi
grep -q "No standalone installation" "$TMP/log" || fail "chromium_runtime.py gives another error: $(cat "$TMP/log")"
python3 scripts/checks/8b-update.py "$res/chromium" || fail "chromium_runtime.py --update from the app"
digest | diff "$TMP/before" - || fail "a Chromium script changed the app"
codesign --verify --strict --deep "$copy" || fail "the signature after the Chromium scripts"
echo "  ok: the app is unchanged and its signature is valid"

echo "▸ prepare.py from a read-only copy"
chmod -R a-w "$copy"
digest > "$TMP/before"
if ! python3 "$res/PhysicalRunner/prepare.py" --platform iOS --unsigned --bundle-prefix com.example --output "$TMP/runner" \
  > "$TMP/runner.json" 2> "$TMP/runner.log"; then
  tail -30 "$TMP/runner.log" >&2
  fail "prepare.py from the read-only app"
fi
python3 -B - "$TMP/runner.json" "$TMP/runner" <<'PY'
import json
import sys
from pathlib import Path

result = json.loads(Path(sys.argv[1]).read_text())
assert result["signed"] is False, result
for key in ("configuration", "runner"):
    assert Path(result[key]).exists() and Path(result[key]).is_relative_to(sys.argv[2]), result
PY
digest | diff "$TMP/before" - || fail "a script changed the app"
chmod u+w "$res/chromium"
digest > "$TMP/before"
python3 -c 'import sys; sys.path.insert(0, sys.argv[1]); import chromium_runtime' "$res/chromium"
if digest | diff "$TMP/before" - > "$TMP/log"; then fail "a changed app was not noticed"; fi
grep -q '^> Contents/Resources/chromium/__pycache__/chromium_runtime.*\.pyc ' "$TMP/log" || fail "the change is not the planted one"
echo "  ok: prepare.py builds the unsigned iOS runner (no device); the app is unchanged"

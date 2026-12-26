#!/bin/bash
# Stage 8b, every stage: links at the old script paths, the installer from the checkout and from an app, the update
# command of chromium_runtime.py, and build-app.sh with stubs of the build tools. Compiles and installs nothing.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd -P)
cd "$ROOT"
# Without a template mktemp ignores TMPDIR.
TMP=$(cd "$(mktemp -d "${TMPDIR:-/tmp}/8b.XXXXXXXX")" && pwd -P)
trap '[[ ! -d "$TMP/disk/Skeleton.app" ]] || hdiutil detach "$TMP/disk" -force > /dev/null; rm -rf "$TMP"' EXIT
fail() { echo "FAIL 8b-sources: $*" >&2; exit 1; }

echo "▸ Links at the old script paths"
old=Imported/BrowserHub/scripts
check_link() {
  local link="$1" file="$2"
  [[ -L "$link" && "$(readlink "$link")" != /* && "$link" -ef "$file" ]]
}
for pair in provision-chromium.py=chromium/provision-chromium.py chromium_runtime.py=chromium/chromium_runtime.py \
  install-extension.sh=install-extension.sh; do
  check_link "$old/${pair%%=*}" "scripts/${pair#*=}" || fail "$old/${pair%%=*} is not a relative link to scripts/${pair#*=}"
done
cp scripts/chromium/chromium_runtime.py "$TMP/copy.py"
if check_link "$TMP/copy.py" scripts/chromium/chromium_runtime.py; then fail "a copy passed as a link"; fi
python3 -B "$old/provision-chromium.py" --help | grep -q -- --sha256 || fail "provision-chromium.py does not run at the old path"
echo "  ok: three relative links; a copy is refused"

echo "▸ install-extension.sh from the checkout"
mkdir "$TMP/chrome"
for script in scripts/install-extension.sh "$old/install-extension.sh"; do
  out=$("$script" --dry-run --chrome-dir "$TMP/chrome" --bin-dir "$TMP/bin" --extension-dir "$TMP/extension")
  grep -Fxq "Would copy $ROOT/chrome-extension to $TMP/extension" <<< "$out" || fail "$script copies from another folder: $out"
  grep -Fq "(path $TMP/bin/browserctl," <<< "$out" || fail "$script names another executable: $out"
done
[[ -z "$(ls -A "$TMP/chrome")" && ! -e "$TMP/bin" && ! -e "$TMP/extension" ]] || fail "the dry run wrote files"
echo "  ok: the dry run finds the extension by both paths and writes nothing"

echo "▸ install-extension.command in an app"
app="$TMP/image/Skeleton.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$TMP/linked"
printf '#!/bin/sh\n' > "$app/Contents/MacOS/browserctl"
chmod +x "$app/Contents/MacOS/browserctl"
cp -R chrome-extension "$app/Contents/Resources/chrome-extension"
cp scripts/install-extension.sh "$app/Contents/Resources/install-extension.command"
installer() {
  "$1/Contents/Resources/install-extension.command" --dry-run --chrome-dir "$TMP/chrome" --extension-dir "$TMP/extension" "${@:2}" 2>&1
}
installer "$app" > "$TMP/out" && installer "$app" --uninstall > "$TMP/out" || { cat "$TMP/out" >&2; fail "the installer of a complete app stops"; }
# The parent of the manifest, or a parent of the extension folder, is a link into the app.
mkdir "$app/Contents/Resources/hosts"
ln -s "$app/Contents/Resources/hosts" "$TMP/linked/NativeMessagingHosts"
ln -s "$app/Contents" "$TMP/linked/contents"
for action in "" --uninstall; do
  for target in "--chrome-dir=$TMP/linked" "--extension-dir=$TMP/linked/contents/new/folder"; do
    option=${target%%=*}
    if installer "$app" "$option" "${target#*=}" ${action:+"$action"} > "$TMP/out"; then fail "accepted $option through a link into the app $action"; fi
    grep -q "^Refusing to write inside the app: " "$TMP/out" || fail "another error for $option $action: $(cat "$TMP/out")"
  done
done
rm -r "$app/Contents/Resources/hosts"
must_move() {
  if installer "$1" > "$TMP/out"; then fail "the installer accepts $2"; fi
  grep -q "^Move it to the Applications folder first" "$TMP/out" || fail "another error for $2: $(cat "$TMP/out")"
  installer "$1" --uninstall > "$TMP/out" || fail "no uninstall from $2: $(cat "$TMP/out")"
}
mkdir -p "$TMP/AppTranslocation/ID/d" "$TMP/disk"
cp -R "$app" "$TMP/AppTranslocation/ID/d/"
# This place is known by its name: no disk query, so a failing diskutil changes nothing.
mkdir "$TMP/no-diskutil"
printf '#!/bin/sh\nexit 1\n' > "$TMP/no-diskutil/diskutil"
chmod +x "$TMP/no-diskutil/diskutil"
PATH="$TMP/no-diskutil:$PATH" must_move "$TMP/AppTranslocation/ID/d/Skeleton.app" "a translocated app"
hdiutil create -quiet -srcfolder "$TMP/image" -fs HFS+ -format UDZO "$TMP/image.dmg"
hdiutil attach -quiet -nobrowse -noautoopen -readonly -mountpoint "$TMP/disk" "$TMP/image.dmg"
must_move "$TMP/disk/Skeleton.app" "an app on a disk image"
hdiutil detach "$TMP/disk" -quiet
[[ -z "$(ls -A "$TMP/chrome")" && ! -e "$TMP/extension" ]] || fail "the dry run wrote files"
echo "  ok: links into the app are refused for install and uninstall; a translocated app and a disk image must move first"

echo "▸ chromium_runtime.py --update with stubs"
for python in python3 /usr/bin/python3; do
  "$python" -B scripts/checks/8b-update.py scripts/chromium || fail "chromium_runtime.py --update with $python"
done

echo "▸ build-app.sh stops when a notice is missing"
# A tree with the files that build-app.sh copies, and a first build step that only leaves a mark.
tree="$TMP/tree"
notices=(LICENSE THIRD_PARTY_NOTICES.md Resources/TerminalUI-NOTICE.md Imported/GestureStageKit/NOTICE.md
  Imported/Swiftail/LICENSE Imported/Swiftail/THIRD-PARTY-NOTICES.md Imported/BrowserHub/THIRD_PARTY_NOTICES.md
  MacPilot/NOTICE.md MacPilot/mac-computer-use/skills/mac-computer-use/LICENSE)
catalog=$(sed -n 's|^COLOR_CATALOG="$ROOT/\(.*\)"$|\1|p' scripts/build-app.sh)
[[ -d "$catalog" ]] || fail "no color catalog in build-app.sh"
for file in "${notices[@]}" scripts/build-app.sh scripts/pick-identity.sh scripts/gesturectl-remote scripts/install-extension.sh \
  scripts/chromium/provision-chromium.py scripts/chromium/chromium_runtime.py chrome-extension/manifest.json \
  chrome-extension/background.js PhysicalRunner/prepare.py PhysicalRunner/Runner/Runner.swift "$catalog/Contents.json" \
  hooks/focus-overlay.swift; do
  mkdir -p "$tree/$(dirname "$file")"
  cp "$file" "$tree/$file"
done
for folder in Sources/*/Resources; do
  mkdir -p "$tree/${folder%/*}"
  cp -R "$folder" "$tree/$folder"
done
mkdir "$tree/GestureLab"
printf '#!/bin/sh\ntouch "%s"\nexit 42\n' "$TMP/build-started" > "$tree/GestureLab/build.sh"
chmod +x "$tree/GestureLab/build.sh"
run_build() { rm -f "$TMP/build-started"; LOCAL_SIGN_IDENTITY=- "$tree/scripts/build-app.sh" > "$TMP/build.log" 2>&1; }
if run_build; then fail "the stub build passed"; fi
[[ -e "$TMP/build-started" ]] || { cat "$TMP/build.log" >&2; fail "with every notice the build did not start"; }
for notice in "${notices[@]}"; do
  mv "$tree/$notice" "$TMP/away"
  if run_build; then fail "the build passed without $notice"; fi
  [[ ! -e "$TMP/build-started" ]] || fail "the build started without $notice"
  grep -Fxq "Missing file for the bundle: $notice" "$TMP/build.log" || fail "the error does not name $notice"
  mv "$TMP/away" "$tree/$notice"
done
echo "  ok: ${#notices[@]} notices, each one stops the build before its first step"

echo "▸ build-app.sh with stubs of the build tools"
cp Resources/{Info.plist,Localizable.xcstrings,InfoPlist.xcstrings} "$tree/Resources/"
cp scripts/{app,simulator}-entitlements.plist "$tree/scripts/"
mkdir "$tree/SimHelper" "$TMP/stubs" "$TMP/failing"
cat > "$tree/GestureLab/build.sh" <<'STUB'
#!/bin/bash
set -e
cd "$(dirname "$0")"
mkdir -p build/GestureLab.app
touch build/GestureLab.app/GestureLab build/GestureLab.app/Info.plist
STUB
cat > "$tree/SimHelper/build.sh" <<'STUB'
#!/bin/bash
set -e
cd "$(dirname "$0")"
mkdir -p build
touch build/GestureHubSimHelper build/SimNetInterceptor.dylib
STUB
# Like SwiftPM: one bundle for each target that declares resources, here each folder with a real file.
# It never removes an old bundle.
cat > "$TMP/stubs/swift" <<'STUB'
#!/bin/bash
set -e
resource_files() { /usr/bin/find "$1" -type f ! -name .DS_Store ! -name '*.pyc'; }
bin="$PWD/.build/release"
case " $* " in *" --show-bin-path "*) echo "$bin"; exit ;; esac
mkdir -p "$bin"
touch "$bin/GestureHub" "$bin/gesturectl"
for folder in Sources/*/Resources; do
  target=$(basename "$(dirname "$folder")")
  [[ "$target" != "${NO_BUNDLE:-}" && -n "$(resource_files "$folder")" ]] || continue
  rm -rf "$bin/GestureHub_$target.bundle"
  mkdir -p "$bin/GestureHub_$target.bundle/Contents"
  cp -R "$folder" "$bin/GestureHub_$target.bundle/Contents/Resources"
  touch "$bin/GestureHub_$target.bundle/Contents/Info.plist"
done
STUB
cat > "$TMP/stubs/xcrun" <<'STUB'
#!/bin/bash
if [[ "$1" == swiftc ]]; then
  while [[ "$1" != -o ]]; do shift; done
  touch "$2"
  exit
fi
[[ "$1" == actool ]] || exec /usr/bin/xcrun "$@"
while [[ "$1" != --compile ]]; do shift; done
touch "$2/Assets.car" "$2/AppIcon.icns"
STUB
cat > "$TMP/stubs/codesign" <<'STUB'
#!/bin/bash
item="${!#}"
case " $* " in
  *" --sign "*".app ")
    [[ -d "$item/Contents" ]] && item="$item/Contents"
    mkdir -p "$item/_CodeSignature"
    touch "$item/_CodeSignature/CodeResources" ;;
esac
STUB
# Prints everything and fails at the end, only for the search that FAIL_FIND names.
cat > "$TMP/failing/find" <<'STUB'
#!/bin/bash
/usr/bin/find "$@"
[[ " $* " != *"$FAIL_FIND"* ]]
STUB
chmod +x "$tree"/*/build.sh "$TMP"/{stubs,failing}/*
stub_build() { PATH="$TMP/stubs:$PATH" LOCAL_SIGN_IDENTITY=- "$tree/scripts/build-app.sh" > "$TMP/build.log" 2>&1; }
built="$tree/build/GestureHub.app"
targets() { (cd "$tree/Sources" && find */Resources -type f ! -name .DS_Store ! -name '*.pyc' | cut -d/ -f1 | sort -u); }
# The app has the bundle of each target with a file in Resources and no other bundle.
own_bundles() {
  diff <(targets | sed 's|.*|GestureHub_&.bundle|') <(cd "$built/Contents/Resources" && ls -d *.bundle | sort) || fail "resource bundles: $1"
}
bin="$tree/.build/release"
for foreign in swift-nio_NIOPosix GestureHub_SwiftailCryptoTests; do
  mkdir -p "$bin/$foreign.bundle/Contents"
  touch "$bin/$foreign.bundle/Contents/Info.plist"
done
stub_build || { cat "$TMP/build.log" >&2; fail "the stub build with foreign bundles"; }
own_bundles "with foreign bundles in the build folder"
for search in "/Resources -type f" " . -type f" " . ! -type d"; do
  if FAIL_FIND="$search" PATH="$TMP/failing:$PATH" "$tree/scripts/build-app.sh" --check-files "$built" > "$TMP/build.log" 2>&1; then
    fail "a failed find ($search) passes the file list"
  fi
  grep -q "^Could not list the " "$TMP/build.log" || fail "a failed find ($search) gives another error: $(cat "$TMP/build.log")"
done
"$tree/scripts/build-app.sh" --check-files "$built" || fail "the file list without a failed find"
# A branch change leaves folders without a tracked file.
mkdir -p "$tree/Sources/EmptyResources/Resources" "$tree/Sources/LeftoverResources/Resources/__pycache__"
touch "$tree/Sources/LeftoverResources/Resources/.DS_Store" "$tree/Sources/LeftoverResources/Resources/__pycache__/old.pyc"
stub_build || { cat "$TMP/build.log" >&2; fail "the stub build with Resources folders that hold no file"; }
own_bundles "with Resources folders that hold no file"
# Any target will do: a later stage moves resources for real.
from=$(targets | head -1)
to=MovedResources
while [[ -e "Sources/$to" ]]; do to=${to}X; done
mkdir "$tree/Sources/$to"
mv "$tree/Sources/$from/Resources" "$tree/Sources/$to/Resources"
stub_build || { cat "$TMP/build.log" >&2; fail "the stub build after a move of resources to another target"; }
[[ -d "$bin/GestureHub_$from.bundle" ]] || fail "the old bundle is not in the build folder; the test shows nothing"
own_bundles "after a move of resources to another target"
rm -r "$bin/GestureHub_$to.bundle"
if NO_BUNDLE=$to stub_build; then fail "the build passes without the bundle of a target"; fi
grep -Fxq "The build made no GestureHub_$to.bundle" "$TMP/build.log" || fail "the error does not name the missing bundle"
[[ -d "$built" ]] || fail "the previous app is gone after a stopped build"
echo "  ok: only the bundles of the targets with files, also after a move; a missing bundle and a failed find stop the script"

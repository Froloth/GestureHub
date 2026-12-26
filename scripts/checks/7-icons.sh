#!/bin/bash
# One icon of each set resolves in a bundle of the app, with the code that the app uses. The bundle holds the resources
# of this build. An app from scripts/build-app.sh can be named as the second argument.
# The app itself does not start: a small program with the same code runs inside a copy of the bundle.
set -euo pipefail
case "$1" in 1|2|2b|3|3b|3c|4a|4b|4c|5|6a|6b|8a|8b) exit 0 ;; esac
ROOT=$(cd "$(dirname "$0")/../.." && pwd -P)
app=${2:-}
library="$ROOT/Sources/SimulatorPanel/IconLibrary.swift"
fail() { echo "FAIL 7-icons: $*" >&2; exit 1; }
TMP=$(mktemp -d "${TMPDIR:-/tmp}/7.XXXXXXXX")
trap 'rm -rf "$TMP"' EXIT
if [[ -z "$app" ]]; then
  app="$TMP/built/GestureHub.app"
  mkdir -p "$app/Contents/Resources"
  cp "$ROOT/Resources/Info.plist" "$app/Contents/"
  # Only the bundle of the target: a build folder keeps the bundle with the name from before the move.
  cp -R "$EYEBUILD_DIR/swift/debug/GestureHub_SimulatorPanel.bundle" "$app/Contents/Resources/"
fi
[[ -d "$app" ]] || fail "missing $app"
copy="$TMP/GestureHub.app"
mkdir -p "$copy/Contents/MacOS"
cp "$app/Contents/Info.plist" "$copy/Contents/"
cp -R "$app/Contents/Resources" "$copy/Contents/Resources"
cat > "$TMP/main.swift" <<'EOF'
import Foundation
for argument in CommandLine.arguments.dropFirst() {
    let parts = argument.split(separator: "/").map(String.init)
    guard let set = IconSet(rawValue: parts[0]), IconLibrary.image(parts[1], set: set) != nil else {
        print("no icon \(argument)")
        exit(1)
    }
}
EOF
icons=()
for folder in "$ROOT"/Sources/SimulatorPanel/Resources/Icons/*/; do
  first=$(find "$folder" -name '*.svg' | sort | head -1)
  icons+=("$(basename "$folder")/$(basename "$first" .svg)")
done
(( ${#icons[@]} >= 2 )) || fail "no icon sets in the sources"
swiftc -swift-version 6 "$library" "$TMP/main.swift" -o "$copy/Contents/MacOS/GestureHub"
"$copy/Contents/MacOS/GestureHub" "${icons[@]}" || fail "the packaged app does not find an icon"
# The name from before the move finds nothing.
sed 's/GestureHub_SimulatorPanel/GestureHub_GestureHub/' "$library" > "$TMP/IconLibrary.swift"
! cmp -s "$library" "$TMP/IconLibrary.swift" || fail "the bundle name is not in $library"
swiftc -swift-version 6 "$TMP/IconLibrary.swift" "$TMP/main.swift" -o "$copy/Contents/MacOS/GestureHub"
if "$copy/Contents/MacOS/GestureHub" "${icons[@]}" > /dev/null; then fail "the old bundle name still finds the icons"; fi
echo "PASS icons of the packaged app: ${icons[*]}"

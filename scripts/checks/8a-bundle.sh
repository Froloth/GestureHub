#!/bin/bash
# Stage 8a/8b bundle check: requires and verifies both built release/dev bundles.
# Requires a non-adhoc signature with a team ID and hardened runtime, and matching
# team IDs for the app and gesturectl. Never prints a team ID, certificate name, or hash.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/../.." && pwd -P)
cd "$ROOT"
STAGE=${1:-8a}
[[ "$STAGE" == "8a" || "$STAGE" == "8b" ]] || exit 0

REL_APP="$ROOT/build/GestureHub.app"
DEV_APP="$ROOT/build/dev/GestureHub.app"

if [[ ! -d "$REL_APP" || ! -d "$DEV_APP" ]]; then
  echo "FAIL 8a-bundle.sh: missing bundle(s); run scripts/build-app.sh and scripts/build-app.sh --dev" >&2
  [[ -d "$REL_APP" ]] || echo "  missing: $REL_APP" >&2
  [[ -d "$DEV_APP" ]] || echo "  missing: $DEV_APP" >&2
  exit 1
fi

check_signed_target() {
  local path="$1" label="$2"
  local info sig team flags
  info=$(codesign -dvv "$path" 2>&1)
  sig=$(printf '%s\n' "$info" | sed -n 's/^Signature=//p')
  [[ "$sig" != "adhoc" ]] || { echo "FAIL $label has ad-hoc signature" >&2; exit 1; }
  team=$(printf '%s\n' "$info" | sed -n 's/^TeamIdentifier=//p')
  [[ -n "$team" && "$team" != "not set" ]] || { echo "FAIL $label has no team identifier" >&2; exit 1; }
  flags=$(printf '%s\n' "$info" | sed -n 's/^CodeDirectory .* flags=//p')
  printf '%s\n' "$flags" | grep -q '(runtime)' || { echo "FAIL $label missing hardened runtime flag" >&2; exit 1; }
  printf '%s\n' "$team"
}

check_bundle() {
  local app="$1" expected_id="$2"
  local id
  id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist")
  [[ "$id" == "$expected_id" ]] || { echo "FAIL $app identifier=$id (expected $expected_id)" >&2; exit 1; }
  [[ -L "$app/Contents/MacOS/mac-cu" && "$(readlink "$app/Contents/MacOS/mac-cu")" == "gesturectl" ]] || {
    echo "FAIL $app missing mac-cu -> gesturectl link" >&2; exit 1;
  }
  [[ -L "$app/Contents/MacOS/browserctl" && "$(readlink "$app/Contents/MacOS/browserctl")" == "gesturectl" ]] || {
    echo "FAIL $app missing browserctl -> gesturectl link" >&2; exit 1;
  }
  codesign --verify --strict --deep "$app"
  local app_team ctl_team
  app_team=$(check_signed_target "$app" "$app")
  ctl_team=$(check_signed_target "$app/Contents/MacOS/gesturectl" "$app/Contents/MacOS/gesturectl")
  [[ "$app_team" == "$ctl_team" ]] || { echo "FAIL $app team differs from embedded gesturectl" >&2; exit 1; }
  local ctl_id
  ctl_id=$(codesign -dv "$app/Contents/MacOS/gesturectl" 2>&1 | sed -n 's/^Identifier=//p')
  [[ "$ctl_id" == "gesturectl" ]] || { echo "FAIL gesturectl identifier=$ctl_id" >&2; exit 1; }
  codesign -d --entitlements - "$app" 2>/dev/null | grep -q "com.apple.security.automation.apple-events" || {
    echo "FAIL $app missing com.apple.security.automation.apple-events entitlement" >&2; exit 1;
  }
  local ko_strings="$app/Contents/Resources/ko.lproj/InfoPlist.strings"
  [[ -f "$ko_strings" ]] || { echo "FAIL $app missing ko.lproj/InfoPlist.strings" >&2; exit 1; }
  python3 - "$ko_strings" <<'PY'
import json, subprocess, sys
raw = subprocess.check_output(["plutil", "-convert", "json", "-o", "-", sys.argv[1]])
data = json.loads(raw)
text = data.get("NSAppleEventsUsageDescription", "")
assert "Apple Events" in text and any("\uac00" <= c <= "\ud7a3" for c in text), (
    f"unexpected NSAppleEventsUsageDescription in {sys.argv[1]}: {text!r}"
)
PY
  echo "  ok: $app ($id, non-adhoc, runtime, matching team)"
}

check_bundle "$REL_APP" "dev.gesturehub.GestureHub"
check_bundle "$DEV_APP" "dev.gesturehub.GestureHub.dev"
dev_name=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleDisplayName' "$DEV_APP/Contents/Info.plist")
[[ "$dev_name" == "GestureHub Dev" ]] || { echo "FAIL dev display name=$dev_name" >&2; exit 1; }
echo "  ok: dev display name is '$dev_name'"

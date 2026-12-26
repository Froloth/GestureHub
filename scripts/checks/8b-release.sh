#!/bin/bash
# Stage 8b, every stage: the guard of package-release.sh. The script runs in a scratch tree with a stub build and
# stubs of security, codesign, xcrun, hdiutil, spctl and gh. Nothing real is built, signed, notarized or uploaded.
# In stage 8b it also reads the real keychain once, if no release certificate is there: the script must stop.
# Prints no certificate name or hash. The codesign stub logs <release> or <other> instead of the identity.
set -euo pipefail

unset SIGN_IDENTITY NOTARY_PROFILE LOCAL_SIGN_IDENTITY
unset ASC_KEY_FILEPATH ASC_KEY_ID ASC_ISSUER_ID
ROOT=$(cd "$(dirname "$0")/../.." && pwd -P)
STAGE=${1:-8b}
# Without a template mktemp ignores TMPDIR.
TMP=$(cd "$(mktemp -d "${TMPDIR:-/tmp}/8b.XXXXXXXX")" && pwd -P)
trap 'rm -rf "$TMP"' EXIT
export TMP
RELEASE_TEAM=HY47J4787Q
show_output=1
fail() { echo "FAIL 8b-release: $*" >&2; (( ! show_output )) || [[ ! -f "$TMP/out" ]] || tail -20 "$TMP/out" >&2; exit 1; }
called() { cut -d' ' -f1 "$TMP/calls" | sort | uniq -c | tr -s ' \n' ' '; }

tree="$TMP/tree"
app="$tree/build/GestureHub.app"
mkdir -p "$tree/scripts" "$tree/Resources" "$TMP/bin" "$TMP/state"
cp "$ROOT/scripts/package-release.sh" "$ROOT"/scripts/{app,simulator}-entitlements.plist "$tree/scripts/"
cp "$ROOT/Resources/Info.plist" "$tree/Resources/"

cat > "$tree/scripts/build-app.sh" <<'STUB'
#!/bin/bash
set -e
echo "build identity=${LOCAL_SIGN_IDENTITY:-unset} args=$*" >> "$TMP/calls"
app="$(dirname "$0")/../build/GestureHub.app/Contents"
mkdir -p "$app/MacOS" "$app/Helpers" "$app/Resources/GestureLab.app"
cp "$(dirname "$0")/../Resources/Info.plist" "$app/Info.plist"
for code in MacOS/GestureHub MacOS/gesturectl Helpers/focus-overlay Resources/GestureHubSimHelper Resources/GestureLab.app/GestureLab \
  Resources/SimNetInterceptor.dylib ${EXTRA_CODE:-}; do
  cp /usr/bin/true "$app/$code"
done
echo '#!/bin/sh' > "$app/Resources/install-extension.command"
STUB

cat > "$TMP/bin/security" <<'STUB'
#!/bin/bash
case "$1" in
  find-identity) cat "$TMP/identities" ;;
  find-certificate) cat "$TMP/certificates" ;;
  *) echo "security $*" >> "$TMP/calls"; exit 99 ;;
esac
STUB

# Keeps identifier, entitlements and options of each signed path, and answers -d and --verify from that.
cat > "$TMP/bin/codesign" <<'STUB'
#!/bin/bash
for path in "$@"; do :; done
key="$TMP/state/$(printf %s "$path" | shasum | cut -c1-16)"
case " $* " in
  *" --sign "*)
    line=codesign
    previous=
    for argument in "$@"; do
      if [[ "$previous" == --sign ]]; then
        [[ "$argument" == "$(cat "$TMP/release.sha")" ]] && argument="<release>" || argument="<other>"
        echo "$argument" > "$key.identity"
      fi
      line="$line $argument"
      previous=$argument
    done
    echo "$line" >> "$TMP/calls"
    : > "$key.entitlements"; : > "$key.options"
    while (( $# )); do
      case "$1" in
        --sign) shift ;;
        --identifier) echo "$2" > "$key.identifier"; shift ;;
        --entitlements) cp "$2" "$key.entitlements"; shift ;;
        --options) echo "$2" > "$key.options"; shift ;;
      esac
      shift
    done
    ;;
  *" --verify "*)
    echo "verify ${path##*/}" >> "$TMP/calls"
    for argument in "$@"; do
      [[ "$argument" == -R=* ]] || continue
      [[ "$argument" == *'certificate leaf[subject.OU] = "HY47J4787Q"'* ]] || exit 3
      [[ "$(cat "$key.identity")" == "<release>" && -z "${REJECT_TEAM:-}" ]] || exit 3
      if [[ "$argument" == *' identifier "'* ]]; then
        [[ "$argument" == *" identifier \"$(cat "$key.identifier")\""* ]] || exit 3
      fi
    done
    ;;
  *" --entitlements "*) [[ -n "${LOSE_ENTITLEMENTS:-}" ]] || cat "$key.entitlements" ;;
  *) [[ "$(cat "$key.options")" != runtime ]] || echo "flags=0x10000(runtime)" >&2 ;;
esac
STUB

cat > "$TMP/bin/xcrun" <<'STUB'
#!/bin/bash
echo "xcrun $*" >> "$TMP/calls"
[[ "$1 $2" != "notarytool submit" ]] || echo "  status: Accepted"
STUB
cat > "$TMP/bin/hdiutil" <<'STUB'
#!/bin/bash
echo "hdiutil $*" >> "$TMP/calls"
for path in "$@"; do :; done
echo image > "$path"
STUB
for name in spctl gh; do printf '#!/bin/bash\necho "%s $*" >> "$TMP/calls"\n' "$name" > "$TMP/bin/$name"; done
chmod +x "$TMP"/bin/* "$tree/scripts/build-app.sh"

# Synthetic certificates.
make_cert() {
  openssl req -x509 -newkey rsa:2048 -nodes -keyout "$TMP/key" -out "$TMP/$1.pem" -days 1 -subj "/CN=$2/OU=$3" > /dev/null 2>&1
  openssl x509 -in "$TMP/$1.pem" -noout -fingerprint -sha1 | sed 's/.*=//; s/://g' > "$TMP/$1.sha"
}
make_cert other "Developer ID Application: Test Other" TESTTEAM11
make_cert release "Developer ID Application: Test Release" "$RELEASE_TEAM"
make_cert development "Apple Development: Test Release" "$RELEASE_TEAM"
keychain() {
  : > "$TMP/identities"; : > "$TMP/certificates"
  local name index=0
  for name in "$@"; do
    index=$((index + 1))
    printf '  %d) %s "%s"\n' "$index" "$(cat "$TMP/$name.sha")" \
      "$(openssl x509 -in "$TMP/$name.pem" -noout -subject -nameopt multiline | sed -n 's/^ *commonName *= *//p')" >> "$TMP/identities"
    { echo "SHA-1 hash: $(cat "$TMP/$name.sha")"; cat "$TMP/$name.pem"; } >> "$TMP/certificates"
  done
}
release() {
  rm -rf "$tree/build" "$TMP/state"; mkdir -p "$TMP/state" "$TMP/work"; : > "$TMP/calls"
  local result=0
  env PATH="$TMP/bin:$PATH" TMPDIR="$TMP/work" "$@" > "$TMP/out" 2>&1 || result=$?
  [[ -z "$(ls -A "$TMP/work")" ]] || fail "the script left files in TMPDIR"
  return "$result"
}
run="$tree/scripts/package-release.sh"
must_stop_untouched() {
  local label="$1"; shift
  if release "$@"; then fail "$label: the script did not stop"; fi
  [[ ! -s "$TMP/calls" ]] || fail "$label: something ran before the stop:$(called)"
  grep -q "$RELEASE_TEAM" "$TMP/out" || fail "$label: the error does not name the team"
  ! grep -Eq "Test Other|Test Release" "$TMP/out" || fail "$label: a certificate name is printed"
}

echo "▸ package-release.sh stops without the release identity"
keychain; must_stop_untouched "empty keychain" "$run"
keychain other; must_stop_untouched "other team" "$run"
keychain development; must_stop_untouched "development certificate of the release team" "$run"
keychain other release
must_stop_untouched "SIGN_IDENTITY of another team (hash)" SIGN_IDENTITY="$(cat "$TMP/other.sha")" "$run"
must_stop_untouched "SIGN_IDENTITY of another team (name)" SIGN_IDENTITY="Developer ID Application: Test Other" "$run"
must_stop_untouched "ad-hoc SIGN_IDENTITY" SIGN_IDENTITY=- "$run"
must_stop_untouched "part of the release name" SIGN_IDENTITY="Test Release" "$run"
grep -q "SIGN_IDENTITY.*SHA-1.*전체 이름" "$TMP/out" || fail "the error does not say what SIGN_IDENTITY takes"
for choice in "$(cat "$TMP/release.sha")" "Developer ID Application: Test Release"; do
  release SIGN_IDENTITY="$choice" "$run" --skip-notarize || fail "an exact SIGN_IDENTITY of the release team was refused"
done
if release "$run" --dryrun || [[ -s "$TMP/calls" ]]; then fail "a misspelled option was accepted"; fi
echo "  ok: 7 keychains and choices and a misspelled option stop before the build"

echo "▸ package-release.sh with the release identity (stubs)"
release "$run" || fail "the release run failed"
sha=$(cat "$TMP/release.sha")
[[ "$(head -1 "$TMP/calls")" == "build identity=- args=" ]] || fail "build-app.sh got another identity or an option: $(head -1 "$TMP/calls")"
sign="codesign --force --options runtime --timestamp --sign <release>"
simulator="--entitlements $tree/scripts/simulator-entitlements.plist"
cat > "$TMP/expected" <<EOF
$sign --identifier dev.gesturehub.GestureLab $simulator $app/Contents/Resources/GestureLab.app
$sign --identifier GestureHubSimHelper $simulator $app/Contents/Resources/GestureHubSimHelper
$sign --identifier SimNetInterceptor $app/Contents/Resources/SimNetInterceptor.dylib
$sign --identifier dev.gesturehub.focus-overlay $app/Contents/Helpers/focus-overlay
$sign --identifier gesturectl $app/Contents/MacOS/gesturectl
$sign --identifier dev.gesturehub.GestureHub --entitlements $tree/scripts/app-entitlements.plist $app
$sign $tree/build/release/GestureHub-$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/Resources/Info.plist").dmg
EOF
grep '^codesign ' "$TMP/calls" | diff "$TMP/expected" - || fail "the signing calls differ (< expected, > actual)"
[[ "$(grep -c '^xcrun notarytool submit ' "$TMP/calls")" == 2 ]] || fail "expected two notarizations"
[[ "$(grep -c '^xcrun notarytool submit .* --keychain-profile gesturehub --wait$' "$TMP/calls")" == 2 ]] || fail "missing default profile"
! grep -q '^gh ' "$TMP/calls" || fail "gh was called"
(cd "$tree/build/release" && ls) | diff <(printf 'GestureHub-%s.dmg\nGestureHub.dmg\n' \
  "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/Resources/Info.plist")") - || fail "other output names"
! grep -Eq "Test Other|Test Release|$sha" "$TMP/out" || fail "a certificate name or hash is printed"
echo "  ok: release team chosen behind another one, order, identifiers, options, entitlements, names"

release ASC_KEY_FILEPATH=test-file ASC_KEY_ID=test-key ASC_ISSUER_ID=test-issuer "$run" || fail "API key run failed"
[[ "$(grep -c '^xcrun notarytool submit .* --key test-file --key-id test-key --issuer test-issuer --wait$' "$TMP/calls")" == 2 ]] || fail "missing API key arguments"
release ASC_KEY_FILEPATH=test-file ASC_KEY_ID=test-key ASC_ISSUER_ID= NOTARY_PROFILE=custom "$run" || fail "profile fallback failed"
[[ "$(grep -c '^xcrun notarytool submit .* --keychain-profile custom --wait$' "$TMP/calls")" == 2 ]] || fail "missing custom profile"
echo "  ok: default profile, API key and incomplete key fallback for both submissions"

stops_before_upload() {
  local label="$1"; shift
  if release "$@"; then fail "$label: the script did not stop"; fi
  ! grep -Eq '^(xcrun|hdiutil) ' "$TMP/calls" || fail "$label: notarization or DMG started"
}
stops_before_upload "signature of another team" REJECT_TEAM=1 "$run"
grep -q '^codesign ' "$TMP/calls" || fail "the signature test did not reach codesign"
stops_before_upload "entitlements lost in the signature" LOSE_ENTITLEMENTS=1 "$run"
grep -q '^codesign ' "$TMP/calls" || fail "the entitlement test did not reach codesign"
stops_before_upload "code outside the plan" EXTRA_CODE=Resources/unplanned "$run"
! grep -q '^codesign ' "$TMP/calls" || fail "code outside the plan was found only after signing"
grep -q 'Resources/unplanned' "$TMP/out" || fail "the error does not name the unplanned code"
# A search that fails after a complete output must stop the script too.
for tool in find file; do
  printf '#!/bin/bash\n"%s" "$@"\nexit 1\n' "$(command -v "$tool")" > "$TMP/bin/$tool"
  chmod +x "$TMP/bin/$tool"
  stops_before_upload "$tool fails in the search for code" "$run"
  ! grep -q '^codesign ' "$TMP/calls" || fail "$tool failed and the script signed"
  rm "$TMP/bin/$tool"
done
echo "  ok: a wrong signature, lost entitlements, unplanned code and a failed search stop before notarization"

echo "▸ Entitlement files that differ from the plan"
app_file="$tree/scripts/app-entitlements.plist"
simulator_file="$tree/scripts/simulator-entitlements.plist"
cp "$app_file" "$TMP/app.plist"; cp "$simulator_file" "$TMP/simulator.plist"
plan_must_stop() {
  local label="$1" option
  for option in --skip-notarize --dry-run; do
    if release "$run" "$option"; then fail "$label: $option did not stop"; fi
    [[ ! -s "$TMP/calls" ]] || fail "$label: $option called:$(called)"
    grep -q 'entitlements.plist' "$TMP/out" || fail "$label: the error does not name the file"
  done
  cp "$TMP/app.plist" "$app_file"; cp "$TMP/simulator.plist" "$simulator_file"
}
cp "$TMP/simulator.plist" "$app_file"; cp "$TMP/app.plist" "$simulator_file"; plan_must_stop "swapped files"
cp "$TMP/app.plist" "$simulator_file"; plan_must_stop "app file for the simulator code"
cp "$TMP/simulator.plist" "$app_file"; plan_must_stop "simulator file for the app"
rm "$app_file"; plan_must_stop "missing app file"
rm "$simulator_file"; plan_must_stop "missing simulator file"
plutil -replace 'com\.apple\.security\.automation\.apple-events' -bool false "$app_file"; plan_must_stop "a key that is false"
release "$run" --dry-run || fail "the restored files do not pass"
echo "  ok: swapped, missing and changed files stop the release and the dry run before the build"

echo "▸ package-release.sh --dry-run"
keychain
release "$run" --dry-run || fail "the dry run failed"
[[ ! -s "$TMP/calls" && ! -e "$tree/build" ]] || fail "the dry run called a tool or wrote a file"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/Resources/Info.plist")
for line in "App identifier: dev.gesturehub.GestureHub" "  identifier: gesturectl" "  identifier: dev.gesturehub.focus-overlay" "  options: runtime, timestamp" \
  "  entitlements: com.apple.security.automation.apple-events" \
  "Output: build/release/GestureHub-$version.dmg" "Output: build/release/GestureHub.dmg"; do
  grep -Fxq -- "$line" "$TMP/out" || fail "the dry run does not print: $line"
done
requirement=$(sed -n 's/^Team requirement: //p' "$TMP/out")
[[ "$requirement" == *"certificate leaf[subject.OU] = \"$RELEASE_TEAM\""* ]] || fail "no team requirement in the dry run"
csreq -r="$requirement" -t > /dev/null || fail "the team requirement does not compile"
if csreq -r="$requirement and" -t > /dev/null 2>&1; then fail "csreq accepts a broken requirement"; fi
echo "  ok: identifier, team requirement, options, entitlements and output names; no tool was called"

# True when a Developer ID Application certificate of the release team is in the PEM list on stdin, valid or not.
has_release_certificate() {
  python3 -B -c '
import re, subprocess, sys
for block in re.findall(r"-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----", sys.stdin.read(), re.S):
    text = subprocess.run(["openssl", "x509", "-noout", "-subject", "-nameopt", "multiline"],
                          input=block, capture_output=True, text=True).stdout
    if re.search(r"commonName *= Developer ID Application", text) and re.search(r"organizationalUnitName *= " + sys.argv[1] + r"$", text, re.M):
        sys.exit(0)
sys.exit(1)' "$RELEASE_TEAM"
}
cat "$TMP/other.pem" "$TMP/release.pem" | has_release_certificate || fail "the release certificate is not recognized"
if cat "$TMP/other.pem" "$TMP/development.pem" | has_release_certificate; then fail "another certificate counts as the release one"; fi

if [[ "$STAGE" != 8b ]]; then
  :
elif security find-certificate -a -p | has_release_certificate; then
  echo "  skipped: a release certificate is in the keychain of this Mac, so the stop without it cannot be shown here"
else
  echo "▸ package-release.sh with the keychain of this Mac"
  show_output=0
  rm "$TMP/bin/security"
  must_stop_untouched "keychain of this Mac" "$run"
  echo "  ok: the release certificate is not here; the script stopped before the build"
fi

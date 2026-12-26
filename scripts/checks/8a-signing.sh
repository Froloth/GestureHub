#!/bin/bash
# Stage 8a checks: signing identity selection (stubbed security + real keychain read-only in stage 8a),
# Info.plist / InfoPlist.xcstrings / app-entitlements, run-dev.sh guards and concurrency/lock tests,
# ensureScenarioFile() path check (stage 8a only), and runtime-derived privacy scan.
# Never prints a certificate name or hash, and never mutates the keychain.
set -euo pipefail

unset LOCAL_SIGN_IDENTITY RELEASE_TEAM

ROOT=$(cd "$(dirname "$0")/../.." && pwd -P)
cd "$ROOT"
STAGE=${1:-8a}
PICK="$ROOT/scripts/pick-identity.sh"
RUN_DEV="$ROOT/scripts/run-dev.sh"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

echo "▸ pick-identity.sh stub tests"
STUB_BIN="$TMP/bin"
mkdir -p "$STUB_BIN"

cat > "$STUB_BIN/security" <<'EOF'
#!/bin/zsh
case "$1" in
  find-identity)
    cat "$STUB_IDENTITIES"
    ;;
  find-certificate)
    cat "$STUB_CERTS"
    ;;
  *)
    echo "unexpected security subcommand: $1" >&2
    exit 99
    ;;
esac
EOF
chmod +x "$STUB_BIN/security"

# Generate synthetic test certs with openssl so no real cert or hash is needed.
make_cert() {
  local name="$1" team="$2" out_pem="$3"
  local key="$TMP/${name}.key"
  openssl req -x509 -newkey rsa:2048 -nodes -keyout "$key" -out "$out_pem" -days 1 \
    -subj "/CN=${name}/OU=${team}" >/dev/null 2>&1
  rm -f "$key"
}

cert_sha1() {
  openssl x509 -in "$1" -noout -fingerprint -sha1 | sed 's/.*=//; s/://g' | tr 'a-f' 'A-F'
}

make_cert "Developer ID Application: Test One" "TESTTEAM11" "$TMP/devid1.pem"
make_cert "Developer ID Application: Test Two" "TESTTEAM22" "$TMP/devid2.pem"
make_cert "Developer ID Application: Release" "M79H9K226Y" "$TMP/release.pem"
make_cert "Apple Development: Test One" "TESTTEAM11" "$TMP/dev1.pem"
make_cert "Apple Development: Test Two" "TESTTEAM22" "$TMP/dev2.pem"

SHA_DEVID1=$(cert_sha1 "$TMP/devid1.pem")
SHA_DEVID2=$(cert_sha1 "$TMP/devid2.pem")
SHA_RELEASE=$(cert_sha1 "$TMP/release.pem")
SHA_DEV1=$(cert_sha1 "$TMP/dev1.pem")
SHA_DEV2=$(cert_sha1 "$TMP/dev2.pem")

write_stub_certs() {
  : > "$TMP/certs.pem"
  local pem sha
  for pem in "$@"; do
    sha=$(cert_sha1 "$pem")
    printf 'SHA-1 hash: %s\n' "$sha" >> "$TMP/certs.pem"
    cat "$pem" >> "$TMP/certs.pem"
  done
}

# 1. Empty keychain -> ad-hoc with warning
printf '     0 valid identities found\n' > "$TMP/ids.txt"
: > "$TMP/certs.pem"
out=$(env PATH="$STUB_BIN:$PATH" STUB_IDENTITIES="$TMP/ids.txt" STUB_CERTS="$TMP/certs.pem" "$PICK" 2>"$TMP/err.txt")
[[ "$out" == "- adhoc -" ]] || { echo "FAIL empty keychain stdout: $out" >&2; exit 1; }
grep -qi "ad-hoc" "$TMP/err.txt" || { echo "FAIL empty keychain missing warning" >&2; exit 1; }

# 2. Release team only -> skipped, ad-hoc with warning
printf '  1) %s "Developer ID Application: Release"\n' "$SHA_RELEASE" > "$TMP/ids.txt"
write_stub_certs "$TMP/release.pem"
out=$(env PATH="$STUB_BIN:$PATH" STUB_IDENTITIES="$TMP/ids.txt" STUB_CERTS="$TMP/certs.pem" "$PICK" 2>"$TMP/err.txt")
[[ "$out" == "- adhoc -" ]] || { echo "FAIL release-only stdout: $out" >&2; exit 1; }
grep -qi "ad-hoc" "$TMP/err.txt" || { echo "FAIL release-only missing warning" >&2; exit 1; }

# 3. Two matching Developer ID teams -> stops with exit 2 and names LOCAL_SIGN_IDENTITY + SHA-1 guidance
printf '  1) %s "Developer ID Application: Test One"\n  2) %s "Developer ID Application: Test Two"\n' \
  "$SHA_DEVID1" "$SHA_DEVID2" > "$TMP/ids.txt"
write_stub_certs "$TMP/devid1.pem" "$TMP/devid2.pem"
rc=0
env PATH="$STUB_BIN:$PATH" STUB_IDENTITIES="$TMP/ids.txt" STUB_CERTS="$TMP/certs.pem" "$PICK" >"$TMP/out.txt" 2>"$TMP/err.txt" || rc=$?
[[ "$rc" == 2 ]] || { echo "FAIL two devid teams exit=$rc (expected 2)" >&2; exit 1; }
grep -q "LOCAL_SIGN_IDENTITY" "$TMP/err.txt" || { echo "FAIL two devid teams missing LOCAL_SIGN_IDENTITY hint" >&2; exit 1; }
grep -q "40-character SHA-1" "$TMP/err.txt" || { echo "FAIL two devid teams missing SHA-1 guidance" >&2; exit 1; }
! grep -q "Test One" "$TMP/out.txt" "$TMP/err.txt" || { echo "FAIL leaked cert name" >&2; exit 1; }

# 3b. Two matching teams with fake non-matching LOCAL_SIGN_IDENTITY -> exit 1 + SHA-1 guidance
fake_sha=$(python3 -c 'print("0" * 40)')
rc=0
env PATH="$STUB_BIN:$PATH" STUB_IDENTITIES="$TMP/ids.txt" STUB_CERTS="$TMP/certs.pem" LOCAL_SIGN_IDENTITY="$fake_sha" "$PICK" >"$TMP/out.txt" 2>"$TMP/err.txt" || rc=$?
[[ "$rc" == 1 ]] || { echo "FAIL unknown LOCAL_SIGN_IDENTITY exit=$rc (expected 1)" >&2; exit 1; }
grep -q "40-character SHA-1" "$TMP/err.txt" || { echo "FAIL bad LOCAL_SIGN_IDENTITY missing SHA-1 guidance" >&2; exit 1; }

# 4. Two matching teams with LOCAL_SIGN_IDENTITY=- -> skips search, returns - adhoc -
out=$(env PATH="$STUB_BIN:$PATH" STUB_IDENTITIES=/nonexistent STUB_CERTS=/nonexistent LOCAL_SIGN_IDENTITY=- "$PICK" 2>"$TMP/err.txt")
[[ "$out" == "- adhoc -" ]] || { echo "FAIL LOCAL_SIGN_IDENTITY=- stdout: $out" >&2; exit 1; }

# 5. Two matching teams with LOCAL_SIGN_IDENTITY=<sha1> -> picks matching one
out=$(env PATH="$STUB_BIN:$PATH" STUB_IDENTITIES="$TMP/ids.txt" STUB_CERTS="$TMP/certs.pem" LOCAL_SIGN_IDENTITY="$SHA_DEVID2" "$PICK" 2>"$TMP/err.txt")
[[ "$out" == "$SHA_DEVID2 developer-id TESTTEAM22" ]] || { echo "FAIL LOCAL_SIGN_IDENTITY pick mismatch" >&2; exit 1; }

# 6. Developer ID preferred over Apple Development (release team also present and skipped)
printf '  1) %s "Developer ID Application: Release"\n  2) %s "Apple Development: Test One"\n  3) %s "Developer ID Application: Test Two"\n' \
  "$SHA_RELEASE" "$SHA_DEV1" "$SHA_DEVID2" > "$TMP/ids.txt"
write_stub_certs "$TMP/release.pem" "$TMP/dev1.pem" "$TMP/devid2.pem"
out=$(env PATH="$STUB_BIN:$PATH" STUB_IDENTITIES="$TMP/ids.txt" STUB_CERTS="$TMP/certs.pem" "$PICK" 2>"$TMP/err.txt")
[[ "$out" == "$SHA_DEVID2 developer-id TESTTEAM22" ]] || { echo "FAIL devid preference mismatch" >&2; exit 1; }

# 7. Two matching Apple Development teams (no Developer ID) -> stops with exit 2
printf '  1) %s "Apple Development: Test One"\n  2) %s "Apple Development: Test Two"\n' \
  "$SHA_DEV1" "$SHA_DEV2" > "$TMP/ids.txt"
write_stub_certs "$TMP/dev1.pem" "$TMP/dev2.pem"
rc=0
env PATH="$STUB_BIN:$PATH" STUB_IDENTITIES="$TMP/ids.txt" STUB_CERTS="$TMP/certs.pem" "$PICK" >"$TMP/out.txt" 2>"$TMP/err.txt" || rc=$?
[[ "$rc" == 2 ]] || { echo "FAIL two dev teams exit=$rc (expected 2)" >&2; exit 1; }
grep -q "LOCAL_SIGN_IDENTITY" "$TMP/err.txt" || { echo "FAIL two dev teams missing hint" >&2; exit 1; }

# 8. Real keychain read-only check: required only in stage 8a; never prints hash or name.
if [[ "$STAGE" == "8a" ]]; then
  real_rc=0
  real_out=$("$PICK" 2>"$TMP/real-err.txt") || real_rc=$?
  if (( real_rc != 0 )); then
    cat "$TMP/real-err.txt" >&2
    echo "FAIL real keychain pick-identity exit=$real_rc" >&2
    exit 1
  fi
  read -r real_sha real_kind real_team <<< "$real_out"
  [[ "$real_kind" == "developer-id" || "$real_kind" == "development" ]] || { echo "FAIL real keychain kind: $real_kind" >&2; exit 1; }
  [[ "$real_team" != "M79H9K226Y" ]] || { echo "FAIL real keychain picked release team" >&2; exit 1; }
  [[ "${#real_sha}" -eq 40 ]] || { echo "FAIL real keychain invalid sha length" >&2; exit 1; }
  echo "  ok: stub tests (8/8) + real keychain kind=$real_kind"
else
  echo "  ok: stub tests (8/8); real keychain check skipped (stage=$STAGE)"
fi

echo "▸ Info.plist, InfoPlist.xcstrings, app-entitlements checks"
python3 - <<'PY'
import json, plistlib
from pathlib import Path

info = plistlib.loads(Path("Resources/Info.plist").read_bytes())
desc = info.get("NSAppleEventsUsageDescription", "")
assert desc and "Apple Events" in desc, f"missing/bad NSAppleEventsUsageDescription in Info.plist: {desc!r}"

ent = plistlib.loads(Path("scripts/app-entitlements.plist").read_bytes())
assert ent.get("com.apple.security.automation.apple-events") is True, f"missing entitlement: {ent!r}"

cat = json.loads(Path("Resources/InfoPlist.xcstrings").read_text(encoding="utf-8"))
locs = cat["strings"]["NSAppleEventsUsageDescription"]["localizations"]
en = locs["en"]["stringUnit"]["value"]
ko = locs["ko"]["stringUnit"]["value"]
assert en and "Apple Events" in en, "missing English localization"
assert ko and "Apple Events" in ko and any("\uac00" <= c <= "\ud7a3" for c in ko), "missing Korean localization"
print("  ok: Info.plist, InfoPlist.xcstrings (en/ko), app-entitlements.plist")
PY

echo "▸ run-dev.sh guard, concurrency, and lock checks"
OPEN_STUB_DIR="$TMP/open-stub"
mkdir -p "$OPEN_STUB_DIR"
cat > "$OPEN_STUB_DIR/open" <<'EOF'
#!/bin/zsh
app=""
typeset -a args
args=()
while (( $# > 0 )); do
  case "$1" in
    -n|-g|-j) shift ;;
    --env|--stdout|--stderr) shift 2 ;;
    --args) shift; args=("$@"); break ;;
    *) app="$1"; shift ;;
  esac
done
(sleep 0.4; exec "$app/Contents/MacOS/GestureHub" "${args[@]}") </dev/null >/dev/null 2>&1 &
EOF
chmod +x "$OPEN_STUB_DIR/open"

FAKE_HOME="$TMP/fake-home"
mkdir -p "$FAKE_HOME/Library/Application Support/GestureHub"
STUB_ENV=(env "PATH=$OPEN_STUB_DIR:$PATH" "HOME=$FAKE_HOME")

FAKE_NONDEV="$TMP/NonDev.app"
mkdir -p "$FAKE_NONDEV/Contents/MacOS"
cp Resources/Info.plist "$FAKE_NONDEV/Contents/Info.plist"
cp /usr/bin/true "$FAKE_NONDEV/Contents/MacOS/GestureHub"
if "${STUB_ENV[@]}" "$RUN_DEV" --app "$FAKE_NONDEV" --state-dir "$TMP/state" >/dev/null 2>&1; then
  echo "FAIL run-dev.sh accepted non-dev bundle ID" >&2
  exit 1
fi

FAKE_DEV_DIR="$TMP/dev-app-dir"
mkdir -p "$FAKE_DEV_DIR"
FAKE_DEV_DIR=$(cd "$FAKE_DEV_DIR" && pwd -P)
FAKE_DEV="$FAKE_DEV_DIR/Dev.app"
mkdir -p "$FAKE_DEV/Contents/MacOS"
cp Resources/Info.plist "$FAKE_DEV/Contents/Info.plist"
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier dev.gesturehub.GestureHub.dev' "$FAKE_DEV/Contents/Info.plist"
cat > "$TMP/fake_app.c" <<'EOF'
#include <unistd.h>
int main(void) {
  sleep(30);
  return 0;
}
EOF
cc "$TMP/fake_app.c" -o "$FAKE_DEV/Contents/MacOS/GestureHub"

if "${STUB_ENV[@]}" "$RUN_DEV" --app "$FAKE_DEV" --state-dir "$FAKE_HOME/Library/Application Support/GestureHub" >/dev/null 2>&1; then
  echo "FAIL run-dev.sh accepted default state directory" >&2
  exit 1
fi
if "${STUB_ENV[@]}" "$RUN_DEV" --app "$FAKE_DEV" --state-dir "$FAKE_HOME/Library/Application Support/GestureHub/sub" >/dev/null 2>&1; then
  echo "FAIL run-dev.sh accepted nested default state directory" >&2
  exit 1
fi

# Concurrent starts with different state directories AND different TMPDIRs.
S1="$TMP/s1"
S2="$TMP/s2"
T1="$TMP/tmp1"
T2="$TMP/tmp2"
mkdir -p "$T1" "$T2"
"${STUB_ENV[@]}" TMPDIR="$T1" "$RUN_DEV" --app "$FAKE_DEV" --state-dir "$S1" >/dev/null 2>&1 &
P1=$!
"${STUB_ENV[@]}" TMPDIR="$T2" "$RUN_DEV" --app "$FAKE_DEV" --state-dir "$S2" >/dev/null 2>&1 &
P2=$!
wait "$P1" || { echo "FAIL concurrent start s1 failed" >&2; exit 1; }
wait "$P2" || { echo "FAIL concurrent start s2 failed" >&2; exit 1; }
PID1=$(<"$S1/dev-app.pid")
PID2=$(<"$S2/dev-app.pid")
if [[ -z "$PID1" || -z "$PID2" || "$PID1" == "$PID2" ]]; then
  echo "FAIL concurrent run-dev.sh recorded colliding PIDs: '$PID1' vs '$PID2'" >&2
  kill "$PID1" "$PID2" 2>/dev/null || true
  exit 1
fi
# Lock must not remain held by either launched app.
zsh -c 'zmodload zsh/system; zsystem flock -t 0 -f fd "$1" && zsystem flock -u "$fd"' _ "$FAKE_DEV_DIR/.run-dev.lock" || {
  echo "FAIL launch lock still held after run-dev.sh returned" >&2
  kill "$PID1" "$PID2" 2>/dev/null || true
  exit 1
}
"$RUN_DEV" --app "$FAKE_DEV" --state-dir "$S2" --quit >/dev/null 2>&1
if ! kill -0 "$PID1" 2>/dev/null; then
  echo "FAIL quitting s2 stopped s1 (PID $PID1)" >&2
  kill "$PID2" 2>/dev/null || true
  exit 1
fi
"$RUN_DEV" --app "$FAKE_DEV" --state-dir "$S1" --quit >/dev/null 2>&1

# Concurrent starts with the SAME state directory: one succeeds, one refuses, one process remains.
S_SAME="$TMP/s-same"
mkdir -p "$S_SAME"
rc1=0; rc2=0
"${STUB_ENV[@]}" "$RUN_DEV" --app "$FAKE_DEV" --state-dir "$S_SAME" >"$TMP/same1.out" 2>"$TMP/same1.err" &
SP1=$!
"${STUB_ENV[@]}" "$RUN_DEV" --app "$FAKE_DEV" --state-dir "$S_SAME" >"$TMP/same2.out" 2>"$TMP/same2.err" &
SP2=$!
wait "$SP1" || rc1=$?
wait "$SP2" || rc2=$?
if ! { { (( rc1 == 0 )) && (( rc2 != 0 )); } || { (( rc1 != 0 )) && (( rc2 == 0 )); }; }; then
  echo "FAIL same-state-dir concurrent starts expected one success and one refusal (rc1=$rc1 rc2=$rc2)" >&2
  cat "$TMP/same1.err" "$TMP/same2.err" >&2 || true
  exit 1
fi
live_count=$(ps -axo pid=,command= | awk -v exec="$FAKE_DEV/Contents/MacOS/GestureHub" '{p=$1; sub(/^[[:space:]]*[0-9]+[[:space:]]+/,""); if ($0==exec || index($0,exec" ")==1) c++} END{print c+0}')
if [[ "$live_count" != "1" ]]; then
  echo "FAIL same-state-dir concurrent starts left $live_count process(es) (expected 1)" >&2
  exit 1
fi
"$RUN_DEV" --app "$FAKE_DEV" --state-dir "$S_SAME" --quit >/dev/null 2>&1

# Lock after SIGKILL of lock holder: kernel releases flock immediately.
S_KILL="$TMP/s-kill"
zsh -c 'zmodload zsh/system; : >> "$1"; zsystem flock -f fd "$1"; echo ready; sleep 60' _ "$FAKE_DEV_DIR/.run-dev.lock" >"$TMP/lock-ready.txt" &
HOLDER_PID=$!
for _ in {1..50}; do
  [[ -s "$TMP/lock-ready.txt" ]] && break
  sleep 0.05
done
[[ -s "$TMP/lock-ready.txt" ]] || { kill -9 "$HOLDER_PID" 2>/dev/null || true; echo "FAIL lock holder did not start" >&2; exit 1; }
kill -9 "$HOLDER_PID"
wait "$HOLDER_PID" 2>/dev/null || true
"${STUB_ENV[@]}" "$RUN_DEV" --app "$FAKE_DEV" --state-dir "$S_KILL" >/dev/null 2>&1 || {
  echo "FAIL run-dev.sh failed after lock holder received SIGKILL" >&2
  exit 1
}
"$RUN_DEV" --app "$FAKE_DEV" --state-dir "$S_KILL" --quit >/dev/null 2>&1

# --quit with a dead PID while another instance of the same app path runs -> exit 1 naming it.
S_DEAD="$TMP/s-dead"
"${STUB_ENV[@]}" "$RUN_DEV" --app "$FAKE_DEV" --state-dir "$S_DEAD" >/dev/null 2>&1
REAL_PID=$(<"$S_DEAD/dev-app.pid")
printf '999999\n' > "$S_DEAD/dev-app.pid"
dead_rc=0
"$RUN_DEV" --app "$FAKE_DEV" --state-dir "$S_DEAD" --quit >"$TMP/dead.out" 2>"$TMP/dead.err" || dead_rc=$?
if (( dead_rc == 0 )) || ! grep -q "$REAL_PID" "$TMP/dead.err"; then
  echo "FAIL --quit with dead PID did not report running PID $REAL_PID (rc=$dead_rc)" >&2
  kill "$REAL_PID" 2>/dev/null || true
  exit 1
fi
kill "$REAL_PID" 2>/dev/null || true
wait "$REAL_PID" 2>/dev/null || true

# Another app path's running GestureHub PID in state dir -> refused and PID file kept.
S_OTHER="$TMP/s-other"
mkdir -p "$S_OTHER"
FAKE_OTHER_APP="$TMP/other/GestureHub.app"
mkdir -p "$FAKE_OTHER_APP/Contents/MacOS"
cp "$FAKE_DEV/Contents/MacOS/GestureHub" "$FAKE_OTHER_APP/Contents/MacOS/GestureHub"
"$FAKE_OTHER_APP/Contents/MacOS/GestureHub" &
OTHER_PID=$!
printf '%s\n' "$OTHER_PID" > "$S_OTHER/dev-app.pid"
other_rc=0
"${STUB_ENV[@]}" "$RUN_DEV" --app "$FAKE_DEV" --state-dir "$S_OTHER" >"$TMP/other.out" 2>"$TMP/other.err" || other_rc=$?
kill "$OTHER_PID" 2>/dev/null || true
wait "$OTHER_PID" 2>/dev/null || true
if (( other_rc == 0 )) || ! grep -q "$OTHER_PID" "$TMP/other.err" || [[ ! -f "$S_OTHER/dev-app.pid" ]]; then
  echo "FAIL other-app PID check failed (rc=$other_rc)" >&2
  exit 1
fi
echo "  ok: run-dev.sh guards, flock/SIGKILL, different TMPDIR, same-state-dir, dead-PID, and other-app PID checks"

if [[ "$STAGE" == "8a" ]]; then
  echo "▸ ensureScenarioFile() folder check"
  python3 - <<'PY'
import re
from pathlib import Path

src = Path("Sources/SimulatorPanel/AppModel.swift").read_text(encoding="utf-8")
m = re.search(r"private func ensureScenarioFile\(\) throws -> URL \{.*?\n    \}", src, re.S)
assert m, "ensureScenarioFile() not found"
body = m.group(0)
assert "EngineEnvironment.shared.stateDirectory" in body, "ensureScenarioFile() does not use EngineEnvironment.shared.stateDirectory"
assert '.appendingPathComponent("Scenarios", isDirectory: true)' in body, "ensureScenarioFile() does not append Scenarios"
assert "applicationSupportDirectory" not in body, "ensureScenarioFile() still hardcodes applicationSupportDirectory"
print("  ok: ensureScenarioFile() source expression verified")
PY

  mkdir -p "$TMP/scenario"
  cat > "$TMP/scenario/main.swift" <<'EOF'
import Foundation
let dir = EngineEnvironment.shared.stateDirectory
    .appendingPathComponent("Scenarios", isDirectory: true)
print(dir.path)
EOF
  swiftc -package-name GestureHub "$ROOT/Sources/GestureCore/EngineEnvironment.swift" "$TMP/scenario/main.swift" -o "$TMP/scenario_check"
  expected_default="${HOME}/Library/Application Support/GestureHub/Scenarios"
  actual_default=$(env -u GESTUREHUB_STATE_DIR "$TMP/scenario_check")
  [[ "$actual_default" == "$expected_default" ]] || { echo "FAIL default scenario dir: $actual_default != $expected_default" >&2; exit 1; }
  custom_dir="$TMP/custom-state"
  actual_custom=$(env GESTUREHUB_STATE_DIR="$custom_dir" "$TMP/scenario_check")
  [[ "$actual_custom" == "$custom_dir/Scenarios" ]] || { echo "FAIL custom scenario dir: $actual_custom != $custom_dir/Scenarios" >&2; exit 1; }
  echo "  ok: ensureScenarioFile() folder matches default without var and <state>/Scenarios with var"
else
  echo "▸ ensureScenarioFile() folder check skipped (stage=$STAGE)"
fi

echo "▸ scripts/ and Resources/ privacy scan"
python3 - <<'PY'
import os, pwd, re, subprocess, sys
from pathlib import Path

# Derive sensitive terms at runtime from the host account and keychain.
# Never embed or print certificate names, personal names, team IDs, or hashes.
generic_accounts = {
    "root", "user", "admin", "runner", "builder", "developer",
    "test", "guest", "agent", "nobody", "staff", "ubuntu", "ci",
}
account_term = None
user = pwd.getpwuid(os.getuid()).pw_name
if len(user) >= 4 and user.lower() not in generic_accounts:
    account_term = re.compile(
        rf"(?<![A-Za-z0-9_]){re.escape(user)}(?![A-Za-z0-9_])|/{re.escape(user)}/",
        re.IGNORECASE,
    )

cert_terms: set[str] = set()
ids_out = subprocess.run(
    ["security", "find-identity", "-v", "-p", "codesigning"],
    capture_output=True, text=True, check=False,
).stdout
certs_out = subprocess.run(
    ["security", "find-certificate", "-a", "-Z", "-p"],
    capture_output=True, text=True, check=False,
).stdout

for line in ids_out.splitlines():
    m = re.match(r'\s*\d+\)\s+([0-9A-Fa-f]{40})\s+"([^"]+)"', line)
    if not m:
        continue
    sha, cn = m.group(1), m.group(2)
    cert_terms.add(sha.lower())
    if ": " in cn:
        holder = cn.split(": ", 1)[1]
        holder = re.sub(r"\s*\([A-Z0-9]{10}\)\s*$", "", holder).strip()
        if len(holder) >= 4:
            cert_terms.add(holder.lower())

team_allowlist = {
    "HY47J4787Q": {"scripts/package-release.sh", "scripts/checks/8b-release.sh", "scripts/checks/8a-signing.sh"},
    "M79H9K226Y": {"scripts/pick-identity.sh", "scripts/checks/8a-signing.sh"},
}
team_pattern = re.compile(r"^[A-Z0-9]{10}$")
for block in re.findall(r"-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----", certs_out, re.S):
    proc = subprocess.run(
        ["openssl", "x509", "-noout", "-subject", "-nameopt", "multiline"],
        input=block, capture_output=True, text=True, check=False,
    )
    for line in proc.stdout.splitlines():
        m = re.match(r"\s*organizationalUnitName\s*=\s*(.+?)\s*$", line)
        if m:
            ou = m.group(1)
            if team_pattern.match(ou):
                cert_terms.add(ou.lower())

print(f"  loaded {len(cert_terms)} certificate term(s)")
home_parent_prefix = str(Path.home().parent) + "/"
sha1_hex = re.compile(r"\b[0-9A-F]{40}\b")
allowed = {("scripts/extract-multi-repos.sh", 309)}
hits = []

for folder in (Path("scripts"), Path("Resources")):
    for path in sorted(folder.rglob("*")):
        if not path.is_file() or path.is_symlink():
            continue
        try:
            text = path.read_text(encoding="utf-8")
        except UnicodeDecodeError:
            continue
        rel = path.as_posix()
        for lineno, line in enumerate(text.splitlines(), 1):
            matched = []
            low = line.lower()
            if account_term and account_term.search(line):
                matched.append("account")
            for term in cert_terms:
                if rel in team_allowlist.get(term.upper(), ()):
                    continue
                if term in low:
                    matched.append("keychain")
                    break
            if home_parent_prefix in line:
                matched.append("local-path")
            if sha1_hex.search(line):
                matched.append("sha1-hash")
            if matched and (rel, lineno) not in allowed:
                hits.append(f"{rel}:{lineno}: {','.join(matched)}")

if hits:
    print("FAIL privacy scan found unexpected hits:", file=sys.stderr)
    for h in hits:
        print(f"  {h}", file=sys.stderr)
    sys.exit(1)
print("  ok: only allowed hit is scripts/extract-multi-repos.sh:309")
PY

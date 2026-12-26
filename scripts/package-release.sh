#!/bin/zsh
# 배포용 DMG를 만든다: Developer ID 서명(강화된 런타임) → 앱 공증·스테이플 → DMG → DMG 공증·스테이플.
#
#   ./scripts/package-release.sh                 # 서명·DMG·공증·스테이플
#   ./scripts/package-release.sh --skip-notarize # 공증 없이 서명한 DMG만
#   ./scripts/package-release.sh --dry-run       # 빌드·서명·업로드 없이, 서명할 내용과 결과 이름만 출력
#
# 필요한 것
#   - 키체인에 있는 팀 HY47J4787Q의 "Developer ID Application" 인증서. 다른 팀의 인증서로는 서명하지 않고 멈춘다.
#     여러 개면 첫 번째를 쓴다. SIGN_IDENTITY(SHA-1 또는 전체 이름)로 고를 수 있다.
#   - ASC_KEY_FILEPATH, ASC_KEY_ID, ASC_ISSUER_ID가 모두 있으면 API 키로 공증한다.
#     그 외에는 키체인 프로필을 쓴다. 아래 명령으로 한 번만 등록한다.
#       xcrun notarytool store-credentials gesturehub --apple-id <Apple ID> --team-id <팀 ID>
#     프로필 이름은 NOTARY_PROFILE로 바꿀 수 있다(기본 gesturehub).
#
# 결과: build/release/GestureHub-<버전>.dmg 와 같은 내용의 build/release/GestureHub.dmg
#       (GitHub Releases에 둘 다 올리면 .../releases/latest/download/GestureHub.dmg 주소가 늘 최신판을 가리킨다)
set -euo pipefail

ROOT=${0:A:h:h}
cd "$ROOT"
NOTARIZE=1
DRY_RUN=0
for arg in "$@"; do
  case "$arg" in
    --skip-notarize) NOTARIZE=0 ;;
    --dry-run) DRY_RUN=1 ;;
    -h|--help) echo "usage: $0 [--skip-notarize] [--dry-run]"; exit 0 ;;
    *) echo "Unknown option: $arg" >&2; exit 64 ;;
  esac
done

RELEASE_TEAM=HY47J4787Q
# Developer ID Application 인증서이고 팀이 릴리스 팀이어야 한다.
TEAM_REQUIREMENT="anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = \"$RELEASE_TEAM\""
APP="$ROOT/build/GestureHub.app"
APP_ID=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$ROOT/Resources/Info.plist")
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/Resources/Info.plist")
OUT="$ROOT/build/release"
DMG="$OUT/GestureHub-$VERSION.dmg"
LATEST_DMG="$OUT/GestureHub.dmg"
VOLUME="GestureHub $VERSION"

# 서명할 코드, 안쪽부터: "Contents 기준 경로|식별자|권한 파일|권한 키". 마지막 줄이 앱이다.
# 권한 파일에는 적힌 키만, 모두 true로 있어야 한다.
# 확장, Chromium 스크립트, 러너 소스, 고지는 코드가 아니어서 앱 서명이 봉인한다. mac-cu와 browserctl은 링크다.
# 시뮬레이터에서 도는 GestureLab·도우미도 같은 인증서로 서명해야 공증을 통과한다.
# 다만 강화된 런타임은 DYLD_ROOT_PATH 같은 환경 변수와 시뮬레이터 런타임 라이브러리 로드를 막아,
# 그대로 서명하면 시뮬레이터에서 실행되지 않는다(GestureLab "No such process", 도우미 "DYLD_ROOT_PATH not set").
# 두 바이너리에만 환경 변수 허용·라이브러리 검증 끔 권한을 붙인다.
SIMULATOR_KEYS="com.apple.security.cs.allow-dyld-environment-variables com.apple.security.cs.disable-library-validation"
APP_KEYS="com.apple.security.automation.apple-events"
typeset -a SIGN_PLAN
SIGN_PLAN=(
  "Resources/GestureLab.app|dev.gesturehub.GestureLab|scripts/simulator-entitlements.plist|$SIMULATOR_KEYS"
  "Resources/GestureHubSimHelper|GestureHubSimHelper|scripts/simulator-entitlements.plist|$SIMULATOR_KEYS"
  "Resources/SimNetInterceptor.dylib|SimNetInterceptor||"
  "Helpers/focus-overlay|dev.gesturehub.focus-overlay||"
  "MacOS/gesturectl|gesturectl||"
  ".|$APP_ID|scripts/app-entitlements.plist|$APP_KEYS"
)
# 위 계획이 다루는 Mach-O 파일. 번들에 다른 실행 코드가 있으면 서명하지 않고 멈춘다.
typeset -a CODE_FILES
CODE_FILES=(
  MacOS/GestureHub
  MacOS/gesturectl
  Helpers/focus-overlay
  Resources/GestureHubSimHelper
  Resources/GestureLab.app/GestureLab
  Resources/SimNetInterceptor.dylib
)
plan_path() { [[ "$1" == . ]] && print -r -- "$APP" || print -r -- "$APP/Contents/$1"; }

# 권한 파일 $1에 나머지 인수의 키만 true로 있는지 확인한다. 키가 없으면 파일이 비어 있어야 한다.
has_entitlements() {
  local file=$1 key expected actual
  shift
  [[ -f "$file" ]] || return 1
  (( $# )) || { [[ ! -s "$file" ]]; return; }
  expected=$({
    print '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>'
    for key in "$@"; do print "<key>$key</key><true/>"; done
    print '</dict></plist>'
  } | plutil -convert xml1 -o - -) || return 1
  actual=$(plutil -convert xml1 -o - -- "$file") || return 1
  [[ "$actual" == "$expected" ]]
}

for entry in "${SIGN_PLAN[@]}"; do
  IFS='|' read -r item identifier entitlements keys <<< "$entry"
  [[ -z "$entitlements" ]] || has_entitlements "$ROOT/$entitlements" ${=keys} \
    || { echo "✗ $identifier 권한 파일이 없거나 키가 계획과 다릅니다: $entitlements" >&2; exit 1; }
done

if (( DRY_RUN )); then
  echo "Dry run: nothing is built, signed, notarized or uploaded."
  echo "App identifier: $APP_ID"
  echo "Version: $VERSION"
  echo "Team requirement: $TEAM_REQUIREMENT"
  for entry in "${SIGN_PLAN[@]}"; do
    IFS='|' read -r item identifier entitlements keys <<< "$entry"
    target=$(plan_path "$item")
    echo "Sign: ${target#$ROOT/}"
    echo "  identifier: $identifier"
    echo "  options: runtime, timestamp"
    echo "  entitlements: ${keys:-none}"
  done
  echo "Sign: ${DMG#$ROOT/}"
  echo "  options: runtime, timestamp"
  (( NOTARIZE )) && echo "Notarize: yes, the app and the DMG" || echo "Notarize: no"
  echo "Volume: $VOLUME"
  echo "Output: ${DMG#$ROOT/}"
  echo "Output: ${LATEST_DMG#$ROOT/}"
  exit 0
fi

# 릴리스 팀의 Developer ID Application 인증서 SHA-1을 출력한다. 인증서 이름은 출력하지 않는다.
release_identity() {
  local ids certs line sha name team
  ids=$(security find-identity -v -p codesigning) || return 1
  certs=$(security find-certificate -a -Z -p) || return 1
  while IFS= read -r line; do
    [[ "$line" =~ '^ *[0-9]+\) ([0-9A-Fa-f]{40}) "(Developer ID Application: .*)"' ]] || continue
    sha=${match[1]:u}
    name=$match[2]
    [[ -z "${SIGN_IDENTITY:-}" || "${SIGN_IDENTITY:u}" == "$sha" || "$SIGN_IDENTITY" == "$name" ]] || continue
    # awk는 끝까지 읽는다. 먼저 끝나면 pipefail 때문에 앞 명령의 SIGPIPE가 실패가 된다.
    team=$(print -r -- "$certs" | awk -v s="$sha" '
        /^SHA-1 hash:/ { hit = (!done && toupper($3) == s); next }
        hit && /-----BEGIN CERTIFICATE-----/ { p = 1 }
        p { print }
        p && /-----END CERTIFICATE-----/ { p = 0; hit = 0; done = 1 }
      ' | openssl x509 -noout -subject -nameopt multiline 2>/dev/null \
        | sed -n 's/^ *organizationalUnitName *= *//p') || continue
    if [[ "$team" == "$RELEASE_TEAM" ]]; then
      print -r -- "$sha"
      return 0
    fi
  done <<< "$ids"
  return 1
}

if ! IDENTITY=$(release_identity); then
  echo "✗ 팀 ${RELEASE_TEAM}의 Developer ID Application 인증서를 찾지 못했습니다. 아무것도 빌드하거나 서명하지 않았습니다." >&2
  [[ -z "${SIGN_IDENTITY:-}" ]] \
    || echo "  SIGN_IDENTITY에는 이 팀 인증서의 SHA-1이나 전체 이름을 적어야 합니다. 이름의 일부는 받지 않습니다." >&2
  exit 1
fi

# 임시 파일. 어떻게 끝나도 지운다. zsh는 신호로 끝날 때 EXIT 트랩을 실행하지 않는다.
WORK=$(mktemp -d "${TMPDIR:-/tmp}/gesturehub-release.XXXXXXXX")
trap 'rm -rf "$WORK"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# 아래에서 전부 다시 서명하므로 ad-hoc으로 만든다.
LOCAL_SIGN_IDENTITY=- ./scripts/build-app.sh
rm -rf "$OUT"; mkdir -p "$OUT"

# 번들의 모든 파일에서 실행 코드를 찾는다. 하나라도 읽지 못하면 멈춘다.
(cd "$APP/Contents" && find . -type f -print0) > "$WORK/files" \
  || { echo "✗ 번들의 파일 목록을 만들지 못했습니다" >&2; exit 1; }
typeset -a found unplanned absent
while IFS= read -r -d '' f; do
  kind=$(file -E -b -- "$APP/Contents/$f") || { echo "✗ 파일 종류를 읽지 못했습니다: $f" >&2; exit 1; }
  [[ "$kind" != Mach-O* ]] || found+=("${f#./}")
done < "$WORK/files"
unplanned=("${(@)found:|CODE_FILES}")
absent=("${(@)CODE_FILES:|found}")
if (( ${#unplanned} + ${#absent} )); then
  echo "✗ 번들의 실행 코드가 서명 계획과 다릅니다. SIGN_PLAN과 CODE_FILES를 고치세요:" >&2
  (( ! ${#unplanned} )) || print -rl -- "  not in the plan: "${^unplanned} >&2
  (( ! ${#absent} )) || print -rl -- "  missing: "${^absent} >&2
  exit 1
fi

echo "▸ Developer ID 서명 (팀 $RELEASE_TEAM)"
sign() { codesign --force --options runtime --timestamp --sign "$IDENTITY" "$@"; }
for entry in "${SIGN_PLAN[@]}"; do
  IFS='|' read -r item identifier entitlements keys <<< "$entry"
  typeset -a sign_args
  sign_args=(--identifier "$identifier")
  [[ -z "$entitlements" ]] || sign_args+=(--entitlements "$ROOT/$entitlements")
  sign "${sign_args[@]}" "$(plan_path "$item")"
done

# 서명 결과를 계획과 비교한다. 팀, 식별자, 강화된 런타임, 권한이 모두 같아야 다음으로 간다.
for entry in "${SIGN_PLAN[@]}"; do
  IFS='|' read -r item identifier entitlements keys <<< "$entry"
  target=$(plan_path "$item")
  codesign --verify --strict -R="$TEAM_REQUIREMENT and identifier \"$identifier\"" "$target" \
    || { echo "✗ 팀이나 식별자가 다릅니다: $target" >&2; exit 1; }
  info=$(codesign -d --verbose=2 "$target" 2>&1)
  [[ "$info" == *"(runtime)"* ]] || { echo "✗ 강화된 런타임이 빠졌습니다: $target" >&2; exit 1; }
  codesign -d --entitlements - --xml "$target" > "$WORK/entitlements.plist" 2>/dev/null \
    && has_entitlements "$WORK/entitlements.plist" ${=keys} \
    || { echo "✗ 권한이 계획과 다릅니다: $target" >&2; exit 1; }
done
codesign --verify --strict --deep --verbose=1 "$APP"

notarize() {
  local -a auth
  if [[ -n "${ASC_KEY_FILEPATH:-}" && -n "${ASC_KEY_ID:-}" && -n "${ASC_ISSUER_ID:-}" ]]; then
    auth=(--key "$ASC_KEY_FILEPATH" --key-id "$ASC_KEY_ID" --issuer "$ASC_ISSUER_ID")
  else
    auth=(--keychain-profile "${NOTARY_PROFILE:-gesturehub}")
  fi
  xcrun notarytool submit "$1" "${auth[@]}" --wait | tee "$OUT/notary.log"
  grep -q 'status: Accepted' "$OUT/notary.log" || { echo "✗ 공증 실패: $1" >&2; exit 1; }
}

if (( NOTARIZE )); then
  # 앱에도 공증 티켓을 붙인다. DMG에서 꺼낸 앱을 인터넷 없이 처음 열어도 Gatekeeper가 통과시킨다.
  echo "▸ 앱 공증(몇 분 걸립니다)"
  ZIP="$OUT/GestureHub-app.zip"
  ditto -c -k --keepParent "$APP" "$ZIP"
  notarize "$ZIP"
  rm -f "$ZIP"
  xcrun stapler staple "$APP"
  xcrun stapler validate "$APP"
fi

echo "▸ DMG 만들기"
STAGE="$WORK/dmg"
mkdir "$STAGE"
ditto "$APP" "$STAGE/GestureHub.app"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "$VOLUME" -srcfolder "$STAGE" -fs HFS+ -format ULFO -ov "$DMG" >/dev/null
sign "$DMG"
codesign --verify --strict -R="$TEAM_REQUIREMENT" "$DMG"

if (( NOTARIZE )); then
  echo "▸ DMG 공증(몇 분 걸립니다)"
  notarize "$DMG"
  rm -f "$OUT/notary.log"
  xcrun stapler staple "$DMG"
  xcrun stapler validate "$DMG"
  spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
  spctl --assess --type exec --verbose=2 "$APP"
else
  echo "▸ 공증 건너뜀(--skip-notarize). 받은 사람은 처음 열 때 '그래도 열기'가 필요합니다."
fi

cp "$DMG" "$LATEST_DMG"
shasum -a 256 "$OUT"/*.dmg
echo "✓ $DMG"

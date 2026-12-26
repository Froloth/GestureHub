#!/bin/zsh
# Prints "<sha1> <kind> <team>" of the identity a local build uses, or "- adhoc -".
# Never prints a certificate or person name; writes nothing to the repository.
# Order: LOCAL_SIGN_IDENTITY ("-" means ad-hoc and skips the keychain search),
# then Developer ID Application, then Apple Development, else ad-hoc with a warning.
# Release team (default M79H9K226Y) is always skipped.
# Do not enable pipefail: pipelines must not fail on early exit.
set -u

RELEASE_TEAM=${RELEASE_TEAM:-M79H9K226Y}

if [[ "${LOCAL_SIGN_IDENTITY:-}" == "-" ]]; then
  print -r -- "- adhoc -"
  exit 0
fi

identities_raw=$(security find-identity -v -p codesigning 2>/dev/null || true)
certs_raw=""
if [[ -n "$identities_raw" ]]; then
  certs_raw=$(security find-certificate -a -Z -p 2>/dev/null || true)
fi

typeset -a found
found=()

while read -r sha kind; do
  [[ -z "$sha" || -z "$kind" ]] && continue
  team=$(print -r -- "$certs_raw" \
    | awk -v s="$sha" '
        /^SHA-1 hash:/ { hit = (tolower($3) == tolower(s)); next }
        hit && /-----BEGIN CERTIFICATE-----/ { p = 1 }
        p && hit { print }
        hit && /-----END CERTIFICATE-----/ { exit }
      ' \
    | openssl x509 -noout -subject -nameopt multiline 2>/dev/null \
    | awk 'match($0, /^ *organizationalUnitName *= */) { print substr($0, RLENGTH + 1); exit }')
  [[ -z "$team" || "$team" == "$RELEASE_TEAM" ]] && continue
  found+=("${sha:u} $kind $team")
done < <(print -r -- "$identities_raw" \
  | sed -nE 's/^ *[0-9]+\) ([0-9A-Fa-f]{40}) "(Developer ID Application|Apple Development): .*/\1 \2/p' \
  | sed 's/Developer ID Application/developer-id/; s/Apple Development/development/')

if [[ -n "${LOCAL_SIGN_IDENTITY:-}" ]]; then
  want="${LOCAL_SIGN_IDENTITY:u}"
  for entry in "${found[@]}"; do
    if [[ "${entry%% *}" == "$want" ]]; then
      print -r -- "$entry"
      exit 0
    fi
  done
  print -r -- "LOCAL_SIGN_IDENTITY must be a 40-character SHA-1 shown by 'security find-identity -v -p codesigning' (or '-' for ad-hoc) for a usable non-release identity." >&2
  exit 1
fi

for kind in developer-id development; do
  typeset -a matches
  matches=(${(M)found:#* $kind *})
  typeset -a teams
  teams=(${(u)matches##* })
  if (( ${#teams} > 1 )); then
    print -r -- "Several $kind teams match: ${teams}. Set LOCAL_SIGN_IDENTITY to the 40-character SHA-1 shown by 'security find-identity -v -p codesigning' (or '-' for ad-hoc)." >&2
    exit 2
  fi
  if (( ${#matches} )); then
    print -r -- "$matches[1]"
    exit 0
  fi
done

print -r -- "warning: no local signing certificate found; falling back to ad-hoc signing (-)" >&2
print -r -- "- adhoc -"

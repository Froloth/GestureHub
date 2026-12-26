#!/bin/bash
# Writes the reference pages of the skills from the catalog entries: skills/gesturehub/catalog/<tool>.md. A long tool also
# has a folder with a page for each action. commands.md has one line for each command of the shell.
#
#   scripts/generate-reference.sh [--server FILE] [FOLDER]
#
# Without --server it builds agent-test-server first.
set -euo pipefail
cd "$(dirname "$0")/.."
folder=skills/gesturehub/catalog
server=
while [[ $# -gt 0 ]]; do
    case "$1" in
        --server) server=${2:?--server needs a file}; shift 2 ;;
        -*) echo "Unknown option $1" >&2; exit 64 ;;
        *) folder=$1; shift ;;
    esac
done
if [[ -z $server ]]; then
    # shellcheck disable=SC2016
    exec eyebuild run generate-reference -- bash -c '
        set -euo pipefail
        swift build --scratch-path "$EYEBUILD_DIR/swift" --product agent-test-server
        scripts/generate-reference.sh --server "$EYEBUILD_DIR/swift/debug/agent-test-server" "$1"' _ "$folder"
fi
pages=$(mktemp -d)
trap 'rm -rf "$pages"' EXIT
"$server" reference "$pages"
mkdir -p "$folder"
# The folder has generated pages only. Those of an action that is gone must go too.
find "$folder" -mindepth 1 \( -name '*.md' -o -type d \) -depth -delete
cp -R "$pages"/ "$folder/"

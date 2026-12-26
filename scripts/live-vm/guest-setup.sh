#!/bin/zsh
# Runs inside the test virtual machine, as its signed-in user. It needs no administrator password.
# What only a person can do (permissions, Chrome settings, display sleep) is listed in README.md.
set -euo pipefail

defaults -currentHost write com.apple.screensaver idleTime -int 0
defaults write com.apple.TextEdit NSShowAppCentricOpenPanelInsteadOfUntitledFile -bool false
mkdir -p "$HOME/livekit/ack" "$HOME/livekit/run" "$HOME/Library/Application Support/mac-cu"

chrome="/Applications/Google Chrome.app"
if [[ -d "$chrome" ]] && ! codesign --verify --strict "$chrome" 2>/dev/null; then
    rm -rf "$chrome"
fi
if [[ ! -d "$chrome" ]]; then
    work=$(mktemp -d)
    curl --fail --silent --show-error --location --output "$work/chrome.dmg" \
        https://dl.google.com/chrome/mac/universal/stable/GGRO/googlechrome.dmg
    mkdir "$work/volume"
    hdiutil attach -nobrowse -readonly -quiet -mountpoint "$work/volume" "$work/chrome.dmg"
    # A copy that keeps the Finder attributes of the disk image fails the strict signature check.
    ditto --noextattr --norsrc "$work/volume/Google Chrome.app" "$chrome"
    hdiutil detach -quiet "$work/volume"
    rm -rf "$work"
fi
codesign --verify --strict "$chrome"
codesign -dv "$chrome" 2>&1 | grep -q '^TeamIdentifier=EQHXZ8M8AV$'
echo "Chrome $(defaults read "$chrome/Contents/Info" CFBundleShortVersionString)"
pmset -g | grep -E 'displaysleep|^ sleep'
"$HOME/livekit/kit/driver" --trust

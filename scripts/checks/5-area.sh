#!/bin/bash
set -euo pipefail
case "$1" in 1|2|2b|3|8a|8b|6a|6b) exit 0 ;; esac
python3 -B scripts/checks/5-area.py
python3 -B scripts/checks/5-engines.py
dir=$(mktemp -d "$EYEBUILD_DIR/peers.XXXXXXXX")
trap 'rm -rf "$dir"' EXIT
cat > "$dir/peer.c" <<'C'
#include <sys/socket.h>
#include <sys/un.h>
#include <string.h>
#include <unistd.h>
int main(int argc, char **argv) {
    alarm(15);
    struct sockaddr_un address = { .sun_family = AF_UNIX };
    if (argc != 2 || strlen(argv[1]) >= sizeof(address.sun_path)) return 2;
    strcpy(address.sun_path, argv[1]);
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (connect(fd, (struct sockaddr *)&address, sizeof(address))) return 3;
    char byte;
    return read(fd, &byte, 1) < 0;
}
C
xcrun clang "$dir/peer.c" -o "$dir/reference"
codesign --force --sign - --identifier test.peer.expected "$dir/reference"
for target in copy other unsigned; do cp "$dir/reference" "$dir/$target"; done
codesign --force --sign - --identifier test.peer.other "$dir/other"
codesign --remove-signature "$dir/unsigned"
HUB_PEER_FIXTURES="$dir" HUB_STREAM_MEASURE=1 swift test --scratch-path "$EYEBUILD_DIR/swift" \
    --disable-automatic-resolution --skip-build --no-parallel --filter 'signedSocketPeer|unreadEventStreamMemory'

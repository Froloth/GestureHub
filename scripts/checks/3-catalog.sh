#!/bin/bash
set -euo pipefail
case "$1" in 1|2|2b|8a) exit 0 ;; esac
probe=$(mktemp -d "$EYEBUILD_DIR/catalog.XXXXXXXX")
trap 'rm -rf "$probe"' EXIT
swiftc -emit-module -module-name HubCatalog -package-name gesturehub Sources/HubCatalog/*.swift -emit-module-path "$probe/HubCatalog.swiftmodule"
for which in entry handler; do
    sed 's/case move$/case move, added/' Tests/HubCatalogTests/Sample.swift |
        sed '/^@Test/,$d; /import Testing/d' > "$probe/Sample.swift"
    if [[ $which == entry ]]; then
        sed -i '' '/func run/,/^    }/s/case .move:/case .move, .added:/' "$probe/Sample.swift"
    else
        sed -i '' '/var entry/,/^    }/s/case .move:/case .move, .added:/' "$probe/Sample.swift"
    fi
    if swiftc -I "$probe" -typecheck "$probe/Sample.swift" 2>"$probe/log"; then exit 1; fi
    grep 'switch must be exhaustive' "$probe/log"
    grep "missing case: '.added'" "$probe/log"
done

# The same for the actions of the simulator tools: a new case needs an entry and a handler.
products="$EYEBUILD_DIR/swift/out/Products/Debug"
map=$(find "$EYEBUILD_DIR/swift/out" -name SimBridge.modulemap -path '*GeneratedModuleMaps*' | head -1)
[[ -e $products/SimulatorTurbo.swiftmodule && -n $map ]] || { echo "Build the package first" >&2; exit 1; }
cp -R Sources/GestureAutomationServer "$probe/server"
for type in GestureAction InputAction InspectAction AppAction SimulatorCommand; do
    file="$probe/server/Catalog/$type.swift"
    sed -i '' "s/^enum $type: .*{\$/&\\
    case added/" "$file"
    grep -q '^    case added$' "$file"
done
if find "$probe/server" -name '*.swift' -print0 | xargs -0 swiftc -typecheck -wmo -module-name GestureAutomationServer -swift-version 5 \
    -target arm64-apple-macosx26.0 -package-name gesturehub -I "$products" -I Sources/SimBridge/include \
    -Xcc "-fmodule-map-file=$map" 2>"$probe/log"; then exit 1; fi
for file in Catalog/{GestureAction,InputAction,InspectAction,AppAction,SimulatorCommand}.swift \
    Handlers/{GestureAction,InputAction,InspectAction,AppAction}+Run.swift Commands/SimulatorCommandLine+Only.swift; do
    # The note with the missing case follows the error of the same file.
    grep -F "/$file:" "$probe/log" | grep 'switch must be exhaustive' || {
        echo "$file takes a new action without a word. The errors of the compiler:" >&2
        grep 'error: ' "$probe/log" | sort -u | head -20 >&2
        exit 1
    }
done
grep "missing case: '.added'" "$probe/log"

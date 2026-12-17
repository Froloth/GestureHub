#!/bin/zsh
# GestureHub 멀티 저장소 추출 및 로컬 Xcode 워크스페이스 구성 스크립트
#
# 단일 저장소(GestureHub)의 커밋 이력을 보존(`git clone --no-hardlinks` + `git filter-repo`)하면서
# 3개의 독립 GPL-3.0 오픈소스 저장소와 로컬 패키지 오버라이드용 Xcode 워크스페이스를 생성·갱신합니다:
#   1. <OUT_DIR>/SensorReplay       (iOS · watchOS · macOS 5채널 센서 리플레이 SDK)
#   2. <OUT_DIR>/GestureStageKit    (macOS 15+ 2D/3D 시뮬레이터 스테이지 UI & Metal ViewInspector)
#   3. <OUT_DIR>/GestureKit         (macOS 15+ 9-모듈 시뮬레이터·실기기 엔진 및 gesturectl CLI / MCP v2)
#   4. <OUT_DIR>/GestureHub.xcworkspace/contents.xcworkspacedata
#
# 사용법:
#   ./scripts/extract-multi-repos.sh
#   ./scripts/extract-multi-repos.sh --out-dir ../
#   ./scripts/extract-multi-repos.sh /path/to/parent-dir --force
set -euo pipefail

SRC_REPO=${0:A:h:h}
DEFAULT_OUT_DIR="${SRC_REPO:h}"
DEFAULT_TEMPLATES_DIR=""

OUT_DIR="$DEFAULT_OUT_DIR"
TEMPLATES_DIR="$DEFAULT_TEMPLATES_DIR"
TARGET_BRANCH="main"
KEEP_TAGS=0
FORCE=0

usage() {
    cat <<'EOF'
Usage: ./scripts/extract-multi-repos.sh [OUT_DIR] [options]

Extracts standalone Git repositories (SensorReplay, GestureStageKit, GestureKit)
with preserved commit history and generates GestureHub.xcworkspace side-by-side.

Options:
  --out-dir <dir>        Parent directory for extracted repositories and .xcworkspace
                         (default: parent directory of GestureHub)
  --templates-dir <dir>  Directory containing GestureKit-{Package.swift,README.md,THIRD_PARTY_NOTICES.md}
                         (falls back to built-in templates when absent)
  --branch <name>        Branch name for extracted standalone repositories (default: main)
  --keep-tags            Preserve pre-extraction monorepo tags instead of stripping them
  --force                Overwrite existing destination repos even if they have uncommitted changes
  -h, --help             Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --out-dir)
            [[ $# -ge 2 ]] || { echo "Error: --out-dir requires a path." >&2; exit 1; }
            OUT_DIR="$2"
            shift 2
            ;;
        --templates-dir)
            [[ $# -ge 2 ]] || { echo "Error: --templates-dir requires a path." >&2; exit 1; }
            TEMPLATES_DIR="$2"
            shift 2
            ;;
        --branch)
            [[ $# -ge 2 ]] || { echo "Error: --branch requires a branch name." >&2; exit 1; }
            TARGET_BRANCH="$2"
            shift 2
            ;;
        --keep-tags)
            KEEP_TAGS=1
            shift
            ;;
        --force)
            FORCE=1
            shift
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        -*)
            echo "Error: Unknown option '$1'" >&2
            usage >&2
            exit 1
            ;;
        *)
            OUT_DIR="$1"
            shift
            ;;
    esac
done

# ---------------------------------------------------------------------------
# Preflight Validation
# ---------------------------------------------------------------------------

command -v git >/dev/null 2>&1 || { echo "Error: git is required." >&2; exit 1; }
git filter-repo --version >/dev/null 2>&1 || {
    echo "Error: git-filter-repo is required (install via 'brew install git-filter-repo')." >&2
    exit 1
}
command -v rsync >/dev/null 2>&1 || { echo "Error: rsync is required." >&2; exit 1; }

[[ -d "$SRC_REPO/.git" ]] || {
    echo "Error: Source repository '$SRC_REPO' is not a Git repository." >&2
    exit 1
}

mkdir -p "$OUT_DIR"
OUT_DIR=${OUT_DIR:A}
SRC_REPO=${SRC_REPO:A}

for repo_name in SensorReplay GestureStageKit GestureKit; do
    dest="$OUT_DIR/$repo_name"
    if [[ "$dest" == "$SRC_REPO" ]]; then
        echo "Error: Destination '$dest' collides with source repository '$SRC_REPO'." >&2
        exit 1
    fi
    if [[ -d "$dest/.git" && "$FORCE" -eq 0 ]]; then
        if [[ -n "$(git -C "$dest" status --porcelain 2>/dev/null || true)" ]]; then
            echo "Error: Existing repository '$dest' has uncommitted changes." >&2
            echo "       Commit or stash changes in '$dest', or re-run with --force." >&2
            exit 1
        fi
    fi
done

SRC_HEAD="$(git -C "$SRC_REPO" rev-parse HEAD)"
GIT_AUTHOR_NAME="$(git -C "$SRC_REPO" config user.name || git -C "$SRC_REPO" log -1 --format='%an')"
GIT_AUTHOR_EMAIL="$(git -C "$SRC_REPO" config user.email || git -C "$SRC_REPO" log -1 --format='%ae')"

TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/gesturehub-extract.XXXXXX")"
cleanup() {
    rm -rf "$TMP_ROOT"
}
trap cleanup EXIT INT TERM

echo "▸ Source repository : $SRC_REPO (HEAD ${SRC_HEAD[1,8]})"
echo "▸ Output parent dir : $OUT_DIR"
echo "▸ Target branch     : $TARGET_BRANCH"

# ---------------------------------------------------------------------------
# Embedded Fallback Writers for GestureKit Standalone Manifest & Docs
# ---------------------------------------------------------------------------

write_gesturekit_package_swift() {
    local out_file="$1"
    if [[ -f "$TEMPLATES_DIR/GestureKit-Package.swift" ]]; then
        cp "$TEMPLATES_DIR/GestureKit-Package.swift" "$out_file"
        return
    fi
    cat >"$out_file" <<'EOF'
// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "GestureKit",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "GestureCore", targets: ["GestureCore"]),
        .library(name: "SimBridge", targets: ["SimBridge"]),
        .library(name: "SimulatorEngine", targets: ["SimulatorEngine"]),
        .library(name: "PhysicalDeviceKit", targets: ["PhysicalDeviceKit"]),
        .library(name: "WebInspectorKit", targets: ["WebInspectorKit"]),
        .library(name: "SimulatorCoordination", targets: ["SimulatorCoordination"]),
        .library(name: "SimulatorTurbo", targets: ["SimulatorTurbo"]),
        .library(name: "GestureAutomationServer", targets: ["GestureAutomationServer"]),
        .library(name: "GestureKit", targets: ["GestureKit"]),
        .executable(name: "gesturectl", targets: ["gesturectl"]),
    ],
    targets: [
        .target(
            name: "SimBridge",
            path: "Sources/SimBridge",
            linkerSettings: [
                .linkedFramework("Foundation"),
                .linkedFramework("AppKit"),
                .linkedFramework("IOSurface"),
            ]
        ),
        .target(
            name: "GestureCore",
            path: "Sources/GestureCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "PhysicalDeviceKit",
            dependencies: ["GestureCore"],
            path: "Sources/PhysicalDeviceKit",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "WebInspectorKit",
            dependencies: ["GestureCore"],
            path: "Sources/WebInspectorKit",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "SimulatorEngine",
            dependencies: ["GestureCore", "SimBridge"],
            path: "Sources/SimulatorEngine",
            resources: [.copy("Resources/SimHelper")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "SimulatorCoordination",
            dependencies: ["GestureCore", "SimBridge", "SimulatorEngine"],
            path: "Sources/SimulatorCoordination",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "SimulatorTurbo",
            dependencies: ["GestureCore", "SimBridge", "SimulatorEngine", "SimulatorCoordination"],
            path: "Sources/SimulatorTurbo",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "GestureAutomationServer",
            dependencies: [
                "GestureCore",
                "SimBridge",
                "SimulatorEngine",
                "SimulatorCoordination",
                "SimulatorTurbo",
                "PhysicalDeviceKit",
                "WebInspectorKit",
            ],
            path: "Sources/GestureAutomationServer",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "GestureKit",
            dependencies: [
                "GestureCore",
                "SimBridge",
                "SimulatorEngine",
                "PhysicalDeviceKit",
                "WebInspectorKit",
                "SimulatorCoordination",
                "SimulatorTurbo",
                "GestureAutomationServer",
            ],
            path: "Sources/GestureKit",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "gesturectl",
            dependencies: ["GestureKit", "SimBridge"],
            path: "Sources/gesturectl",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "GestureKitTests",
            dependencies: [
                "GestureCore",
                "SimBridge",
                "SimulatorEngine",
                "PhysicalDeviceKit",
                "WebInspectorKit",
                "SimulatorCoordination",
                "SimulatorTurbo",
                "GestureAutomationServer",
                "GestureKit",
            ],
            path: "Tests/GestureKitTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
EOF
}

write_gesturekit_readme() {
    local out_file="$1"
    if [[ -f "$TEMPLATES_DIR/GestureKit-README.md" ]]; then
        cp "$TEMPLATES_DIR/GestureKit-README.md" "$out_file"
        return
    fi
    cat >"$out_file" <<'EOF'
# GestureKit

Modular Swift SDK, `gesturectl` CLI, and MCP v2 automation engine for Apple Simulators & physical devices (macOS 15+, Swift 6.2, GPL-3.0).

## SwiftPM Integration

```swift
dependencies: [
    .package(url: "https://github.com/Froloth/GestureKit.git", from: "2.3.0"),
]
```

Products: `GestureCore`, `SimBridge`, `SimulatorEngine`, `PhysicalDeviceKit`, `WebInspectorKit`, `SimulatorCoordination`, `SimulatorTurbo`, `GestureAutomationServer`, `GestureKit` (umbrella), and `gesturectl` (executable).

See [LICENSE](LICENSE) (GPL-3.0) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
EOF
}

write_gesturekit_notices() {
    local out_file="$1"
    if [[ -f "$TEMPLATES_DIR/GestureKit-THIRD_PARTY_NOTICES.md" ]]; then
        cp "$TEMPLATES_DIR/GestureKit-THIRD_PARTY_NOTICES.md" "$out_file"
        return
    fi
    cat >"$out_file" <<'EOF'
# Third-Party Notices / 서드파티 고지

`GestureKit` and `gesturectl` are distributed under the GNU General Public License v3.0 ([LICENSE](LICENSE)).
Portions of the design and protocol contracts were adapted and re-implemented in Swift/Objective-C from `mac-pilot` and `mac-computer-use` under the MIT License notices preserved below.

## mac-pilot

```text
MIT License

Copyright (c) 2026 oozoofrog

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## mac-computer-use

```text
MIT License

Copyright (c) 2026 BrickleRex

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```
EOF
}

# ---------------------------------------------------------------------------
# Git Clone, Rewrite & Atomic Install Helpers
# ---------------------------------------------------------------------------

prepare_stage_clone() {
    local name="$1"
    local stage="$TMP_ROOT/$name"
    rm -rf "$stage"
    git clone --no-hardlinks --quiet "$SRC_REPO" "$stage" >/dev/null
    git -C "$stage" checkout -B "$TARGET_BRANCH" "$SRC_HEAD" --quiet >/dev/null
    git -C "$stage" remote remove origin >/dev/null 2>&1 || true

    local br
    for br in ${(f)"$(git -C "$stage" for-each-ref --format='%(refname:short)' refs/heads/)"}; do
        if [[ -n "$br" && "$br" != "$TARGET_BRANCH" ]]; then
            git -C "$stage" branch -D "$br" >/dev/null
        fi
    done

    if [[ "$KEEP_TAGS" -eq 0 ]]; then
        local tag_name
        for tag_name in ${(f)"$(git -C "$stage" tag -l)"}; do
            if [[ -n "$tag_name" ]]; then
                git -C "$stage" tag -d "$tag_name" >/dev/null
            fi
        done
    fi

    printf '%s\n' "$stage"
}

commit_if_changed() {
    local stage="$1"
    local msg="$2"
    git -C "$stage" add -A
    if [[ -n "$(git -C "$stage" status --porcelain)" ]]; then
        git -C "$stage" \
            -c user.name="$GIT_AUTHOR_NAME" \
            -c user.email="$GIT_AUTHOR_EMAIL" \
            commit --no-gpg-sign --quiet -m "$msg"
    fi
}

install_stage_repo() {
    local stage="$1"
    local dest="$2"
    local name="$3"

    local existing_origin=""
    if [[ -d "$dest/.git" ]]; then
        existing_origin="$(git -C "$dest" remote get-url origin 2>/dev/null || true)"
        if [[ "$existing_origin" == "$SRC_REPO" || "$existing_origin" == */GestureHub || "$existing_origin" == */GestureHub.git ]]; then
            existing_origin=""
        fi
    fi

    rm -rf "$stage/.git/filter-repo"
    mkdir -p "$dest"
    rsync -a --delete "$stage/" "$dest/"

    if [[ -n "$existing_origin" ]]; then
        git -C "$dest" remote remove origin 2>/dev/null || true
        git -C "$dest" remote add origin "$existing_origin"
    fi

    local commits head_sha
    commits="$(git -C "$dest" rev-list --count HEAD)"
    head_sha="$(git -C "$dest" rev-parse --short HEAD)"
    echo "  ✓ $name -> $dest ($commits commits, HEAD $head_sha)"
}

# ---------------------------------------------------------------------------
# 1. Extract SensorReplay
# ---------------------------------------------------------------------------

extract_sensor_replay() {
    echo "▸ [1/3] Extracting SensorReplay..."
    local stage
    stage="$(prepare_stage_clone SensorReplay)"

    git -C "$stage" filter-repo \
        --subdirectory-filter Packages/SensorReplay \
        --prune-empty always \
        --force \
        --quiet

    if [[ -d "$SRC_REPO/Packages/SensorReplay" ]]; then
        rsync -a --delete \
            --exclude '.git' \
            --exclude '.build' \
            --exclude '.swiftpm' \
            --exclude '.DS_Store' \
            "$SRC_REPO/Packages/SensorReplay/" "$stage/"
    fi

    cp "$SRC_REPO/LICENSE" "$stage/LICENSE"
    if [[ ! -f "$stage/.gitignore" ]]; then
        cat >"$stage/.gitignore" <<'EOF'
.build/
.swiftpm/
*.xcodeproj
*.xcworkspace
xcuserdata/
*.xcuserstate
.DS_Store
EOF
    fi

    commit_if_changed "$stage" "chore: finalize standalone SensorReplay GPL-3.0 package"
    install_stage_repo "$stage" "$OUT_DIR/SensorReplay" "SensorReplay"
}

# ---------------------------------------------------------------------------
# 2. Extract GestureStageKit
# ---------------------------------------------------------------------------

extract_gesture_stage_kit() {
    echo "▸ [2/3] Extracting GestureStageKit..."
    local stage
    stage="$(prepare_stage_clone GestureStageKit)"

    git -C "$stage" filter-repo \
        --path Packages/GestureStageKit \
        --path Packages/ViewInspector/Sources \
        --path Packages/ViewInspector/Resources \
        --path Packages/ViewInspector/Tests \
        --path Packages/ViewInspector/NOTICE.md \
        --path Sources/GestureHub/ScreenView.swift \
        --path Sources/GestureHub/DeviceChrome.swift \
        --path Sources/GestureHub/Foldable3DView.swift \
        --path Sources/GestureHub/FoldControls.swift \
        --path Sources/GestureHub/InspectorGesturePreview.swift \
        --path Sources/GestureHub/AXInspectorModel.swift \
        --path Sources/GestureHub/VisionModel.swift \
        --path Sources/GestureHub/ViewInspectorHost.swift \
        --path LICENSE \
        --path-rename Packages/GestureStageKit/: \
        --path-rename Packages/ViewInspector/Sources/:Sources/ \
        --path-rename Packages/ViewInspector/Resources/:Sources/ViewInspector/Resources/ \
        --path-rename Packages/ViewInspector/Tests/:Tests/ \
        --path-rename Packages/ViewInspector/NOTICE.md:NOTICE.md \
        --path-rename Sources/GestureHub/:Sources/SimulatorStageUI/ \
        --prune-empty always \
        --force \
        --quiet

    if [[ -d "$SRC_REPO/Packages/GestureStageKit" ]]; then
        rsync -a --delete \
            --exclude '.git' \
            --exclude '.build' \
            --exclude '.swiftpm' \
            --exclude '.DS_Store' \
            "$SRC_REPO/Packages/GestureStageKit/" "$stage/"
    fi

    cp "$SRC_REPO/LICENSE" "$stage/LICENSE"
    if [[ ! -f "$stage/.gitignore" ]]; then
        cat >"$stage/.gitignore" <<'EOF'
.build/
.swiftpm/
*.xcodeproj
*.xcworkspace
xcuserdata/
*.xcuserstate
.DS_Store
__pycache__/
*.pyc
EOF
    fi

    commit_if_changed "$stage" "chore: finalize standalone GestureStageKit GPL-3.0 package"
    install_stage_repo "$stage" "$OUT_DIR/GestureStageKit" "GestureStageKit"
}

# ---------------------------------------------------------------------------
# 3. Extract GestureKit
# ---------------------------------------------------------------------------

extract_gesture_kit() {
    echo "▸ [3/3] Extracting GestureKit..."
    local stage
    stage="$(prepare_stage_clone GestureKit)"

    git -C "$stage" filter-repo \
        --path Sources/SimBridge \
        --path Sources/GestureCore \
        --path Sources/SimulatorEngine \
        --path Sources/PhysicalDeviceKit \
        --path Sources/WebInspectorKit \
        --path Sources/SimulatorCoordination \
        --path Sources/SimulatorTurbo \
        --path Sources/GestureAutomationServer \
        --path Sources/GestureKit \
        --path Sources/gesturectl \
        --path Tests/GestureKitTests \
        --path SimHelper \
        --path PhysicalRunner \
        --path GestureLab \
        --path-glob 'scripts/gesturectl-remote*' \
        --path skills/gesturehub \
        --path docs/CAPABILITY_LEDGER.md \
        --path LICENSE \
        --prune-empty always \
        --force \
        --quiet

    local -a synced_dirs=(
        Sources/SimBridge
        Sources/GestureCore
        Sources/SimulatorEngine
        Sources/PhysicalDeviceKit
        Sources/WebInspectorKit
        Sources/SimulatorCoordination
        Sources/SimulatorTurbo
        Sources/GestureAutomationServer
        Sources/GestureKit
        Sources/gesturectl
        Tests/GestureKitTests
        SimHelper
        PhysicalRunner
        GestureLab
        skills/gesturehub
    )
    local rel
    for rel in "${synced_dirs[@]}"; do
        if [[ -d "$SRC_REPO/$rel" ]]; then
            mkdir -p "$stage/$rel"
            rsync -a --delete \
                --exclude 'build' \
                --exclude '.build' \
                --exclude '.swiftpm' \
                --exclude '__pycache__' \
                --exclude '*.pyc' \
                --exclude '.DS_Store' \
                "$SRC_REPO/$rel/" "$stage/$rel/"
        fi
    done

    mkdir -p "$stage/scripts" "$stage/docs"
    for remote_file in "$SRC_REPO"/scripts/gesturectl-remote*(N); do
        cp -p "$remote_file" "$stage/scripts/"
    done
    if [[ -f "$SRC_REPO/docs/CAPABILITY_LEDGER.md" ]]; then
        cp "$SRC_REPO/docs/CAPABILITY_LEDGER.md" "$stage/docs/CAPABILITY_LEDGER.md"
    fi

    rm -rf "$stage/SimHelper/build" "$stage/GestureLab/build"

    write_gesturekit_package_swift "$stage/Package.swift"
    write_gesturekit_readme "$stage/README.md"
    write_gesturekit_notices "$stage/THIRD_PARTY_NOTICES.md"
    cp "$SRC_REPO/LICENSE" "$stage/LICENSE"

    cat >"$stage/.gitignore" <<'EOF'
.build/
build/
.swiftpm/
*.xcodeproj
*.xcworkspace
xcuserdata/
*.xcuserstate
SimHelper/build/
GestureLab/build/
.DS_Store
__pycache__/
*.pyc
EOF

    [[ -f "$stage/scripts/gesturectl-remote" ]] && chmod +x "$stage/scripts/gesturectl-remote"
    [[ -f "$stage/SimHelper/build.sh" ]] && chmod +x "$stage/SimHelper/build.sh"
    [[ -f "$stage/GestureLab/build.sh" ]] && chmod +x "$stage/GestureLab/build.sh"

    commit_if_changed "$stage" "chore: finalize standalone GestureKit GPL-3.0 package manifest and documentation"
    install_stage_repo "$stage" "$OUT_DIR/GestureKit" "GestureKit"
}

# ---------------------------------------------------------------------------
# 4. Generate GestureHub.xcworkspace for Local Multi-Package Override
# ---------------------------------------------------------------------------

write_xcworkspace() {
    local ws_dir="$OUT_DIR/GestureHub.xcworkspace"
    local ws_file="$ws_dir/contents.xcworkspacedata"
    local gesturehub_ref="GestureHub"

    if [[ ! -d "$OUT_DIR/GestureHub" ]]; then
        gesturehub_ref="$(python3 -c 'import os, sys; print(os.path.relpath(sys.argv[1], sys.argv[2]))' "$SRC_REPO" "$OUT_DIR")"
    fi

    mkdir -p "$ws_dir"
    cat >"$ws_file" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<Workspace
   version = "1.0">
   <FileRef
      location = "group:${gesturehub_ref}">
   </FileRef>
   <FileRef
      location = "group:GestureKit">
   </FileRef>
   <FileRef
      location = "group:GestureStageKit">
   </FileRef>
   <FileRef
      location = "group:SensorReplay">
   </FileRef>
</Workspace>
EOF
    echo "  ✓ Workspace -> $ws_file"
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

extract_sensor_replay
extract_gesture_stage_kit
extract_gesture_kit
write_xcworkspace

cat <<EOF

All standalone GPL-3.0 repositories and Xcode workspace are ready under $OUT_DIR:
  - $OUT_DIR/SensorReplay
  - $OUT_DIR/GestureStageKit
  - $OUT_DIR/GestureKit
  - $OUT_DIR/GestureHub.xcworkspace

Open $OUT_DIR/GestureHub.xcworkspace in Xcode to automatically override remote
Froloth/{GestureKit,GestureStageKit,SensorReplay} package URLs with local packages.
EOF

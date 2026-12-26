#!/bin/bash
# Stage 9: the plugin's hooks for Claude Code, their absence for Codex, and the old mac-cu paths they read.
set -euo pipefail
cd "$(dirname "$0")/../.."
python3 -B scripts/validate_plugin.py
python3 -B hooks/focus.py selftest
python3 -B - <<'PY'
import json, re
from pathlib import Path

def load(path):
    return json.loads(Path(path).read_text())

hooks = load("hooks/hooks.json")
assert hooks["modules"] == ["./register.tsx"]
matcher = hooks["hooks"]["PostToolUse"][0]["matcher"]
prefixes = ("mcp__mac-cu__", "mcp__gesturehub__", "mcp__plugin_gesturehub_gesturehub__")
for prefix in prefixes:
    for tool in ("act", "get_app_state", "browser", "tutor"):
        assert re.fullmatch(matcher, prefix + tool), prefix + tool
    for tool in ("gesture", "device", "help"):
        assert not re.fullmatch(matcher, prefix + tool), prefix + tool
for event, entries in hooks["hooks"].items():
    for hook in entries[0]["hooks"]:
        assert hook["timeout"] <= 5, f"{event}: a hook must end by itself"
        assert '"${CLAUDE_PLUGIN_ROOT}/hooks/focus.py"' in hook["command"], event
register = Path("hooks/register.tsx").read_text()
for text in (*prefixes, "Library/Application Support/mac-cu`", "modes.json", "always-allow.txt", "mac-cu-status"):
    assert text in register, text
assert 'SUPPORT / "modes.json"' in Path("hooks/focus.py").read_text()
assert load(".codex-plugin/plugin.json")["hooks"] == {"hooks": {}}, "Codex must not run the Claude hooks"
assert load(".claude-plugin/plugin.json")["types"] == "./hooks/types/index.d.ts"
assert Path("hooks/focus-overlay.swift").is_file()
print("ok: hooks, three prefixes, four tools, empty Codex override")
PY
python3 -B scripts/checks/9-focus.py
if command -v claude >/dev/null && claude plugin test --help >/dev/null 2>&1; then
    copy=$(mktemp -d)
    trap 'rm -rf "$copy"' EXIT
    mkdir "$copy/.claude-plugin"
    cp -R hooks "$copy/"
    cp .claude-plugin/plugin.json "$copy/.claude-plugin/"
    cp Tests/hooks/modes.test.tsx "$copy/"
    claude plugin test "$copy"
else
    echo "NOT RUN: Tests/hooks/modes.test.tsx needs Claude Code's 'plugin test'"
fi

#!/usr/bin/env python3
"""Validate the GestureHub plugin packaging.

Checks that the Claude Code and Codex manifests are valid JSON and agree with skills/gesturehub/SKILL.md on name,
version, description and skill path, that every reference document exists and is linked from SKILL.md, that the
documented error patterns still occur in the Swift sources, and that no private or company identifier is present in
the repository's text files. Prints every violation and exits 1 when there is any; exits 0 otherwise.

Usage: python3 scripts/validate_plugin.py
"""
from __future__ import annotations

import json
import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PLUGIN = "gesturehub"
OWNER = "Froloth"
SKILL_DIR = Path("skills") / PLUGIN
SKILL_MD = SKILL_DIR / "SKILL.md"
REFERENCES = SKILL_DIR / "references"

CLAUDE_PLUGIN = Path(".claude-plugin/plugin.json")
CLAUDE_MARKETPLACE = Path(".claude-plugin/marketplace.json")
CODEX_PLUGIN = Path(".codex-plugin/plugin.json")
CODEX_MARKETPLACE = Path(".agents/plugins/marketplace.json")

# Split so that this file does not match its own scan.
FORBIDDEN = ["ka" + "kao", "tal" + "k-", "it" + "eam", "in" + "house"]
TEXT_SUFFIXES = {
    ".swift", ".m", ".h", ".c", ".md", ".json", ".py", ".sh", ".plist", ".txt", ".yml", ".yaml", ".xcconfig",
    ".pbxproj", ".entitlements", ".strings", ".xcstrings", ".toml", ".html", ".js", ".css", ".mjs", ".ts",
}
MAX_SCAN_BYTES = 2_000_000

errors: list[str] = []


def fail(message: str) -> None:
    errors.append(message)


def load_json(rel: Path) -> dict | None:
    path = ROOT / rel
    if not path.is_file():
        fail(f"{rel}: missing")
        return None
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (json.JSONDecodeError, UnicodeDecodeError) as exc:
        fail(f"{rel}: invalid JSON ({exc})")
        return None
    if not isinstance(data, dict):
        fail(f"{rel}: top level must be an object")
        return None
    return data


def parse_frontmatter(text: str) -> dict[str, str]:
    """Reads `name`, `description` and `metadata.version` from simple YAML frontmatter."""
    match = re.match(r"---\n(.*?)\n---\n", text, re.S)
    if not match:
        return {}
    out: dict[str, str] = {}
    in_metadata = False
    for line in match.group(1).split("\n"):
        if re.match(r"^metadata:\s*$", line):
            in_metadata = True
            continue
        nested = re.match(r"^\s+([A-Za-z_-]+):\s*(.*)$", line)
        if in_metadata and nested:
            out["metadata." + nested.group(1)] = nested.group(2).strip().strip("\"'")
            continue
        top = re.match(r"^([A-Za-z_-]+):\s*(.*)$", line)
        if top:
            in_metadata = False
            out[top.group(1)] = top.group(2).strip()
    return out


def check_equal(label: str, values: dict[str, object], expected: object) -> None:
    for source, value in values.items():
        if value != expected:
            fail(f"{label} mismatch: {source} = {value!r}, expected {expected!r}")


def resolve_skills(manifest: Path, value: object) -> None:
    """The manifest's `skills` path must lead to skills/gesturehub/SKILL.md."""
    if not isinstance(value, str) or not value.startswith("./"):
        fail(f"{manifest}: `skills` must be a ./relative path string, got {value!r}")
        return
    if not (ROOT / value / PLUGIN / "SKILL.md").is_file() and (ROOT / value).resolve() != (ROOT / SKILL_DIR).resolve():
        fail(f"{manifest}: skills path {value!r} does not contain {PLUGIN}/SKILL.md")


def check_manifests() -> None:
    claude_plugin = load_json(CLAUDE_PLUGIN)
    claude_market = load_json(CLAUDE_MARKETPLACE)
    codex_plugin = load_json(CODEX_PLUGIN)
    codex_market = load_json(CODEX_MARKETPLACE)

    skill_path = ROOT / SKILL_MD
    if not skill_path.is_file():
        fail(f"{SKILL_MD}: missing")
        return
    skill = parse_frontmatter(skill_path.read_text(encoding="utf-8"))
    for key in ("name", "description", "metadata.version"):
        if not skill.get(key):
            fail(f"{SKILL_MD}: frontmatter `{key}` missing")

    names: dict[str, object] = {"SKILL.md": skill.get("name")}
    versions: dict[str, object] = {"SKILL.md metadata.version": skill.get("metadata.version")}
    descriptions: dict[str, object] = {}
    skill_description = skill.get("description")

    if claude_plugin is not None:
        names[str(CLAUDE_PLUGIN)] = claude_plugin.get("name")
        versions[str(CLAUDE_PLUGIN)] = claude_plugin.get("version")
        descriptions[str(CLAUDE_PLUGIN)] = claude_plugin.get("description")
        resolve_skills(CLAUDE_PLUGIN, claude_plugin.get("skills"))
        if (claude_plugin.get("author") or {}).get("name") != OWNER:
            fail(f"{CLAUDE_PLUGIN}: author.name must be {OWNER}")
    if codex_plugin is not None:
        names[str(CODEX_PLUGIN)] = codex_plugin.get("name")
        versions[str(CODEX_PLUGIN)] = codex_plugin.get("version")
        descriptions[str(CODEX_PLUGIN)] = codex_plugin.get("description")
        interface = codex_plugin.get("interface") or {}
        descriptions[f"{CODEX_PLUGIN} interface.longDescription"] = interface.get("longDescription")
        resolve_skills(CODEX_PLUGIN, codex_plugin.get("skills"))
        if (codex_plugin.get("author") or {}).get("name") != OWNER:
            fail(f"{CODEX_PLUGIN}: author.name must be {OWNER}")
        for key in ("displayName", "shortDescription"):
            if not interface.get(key):
                fail(f"{CODEX_PLUGIN}: interface.{key} missing")

    if claude_market is not None:
        if (claude_market.get("owner") or {}).get("name") != OWNER:
            fail(f"{CLAUDE_MARKETPLACE}: owner.name must be {OWNER}")
        entries = [p for p in claude_market.get("plugins", []) if isinstance(p, dict) and p.get("name") == PLUGIN]
        if len(entries) != 1:
            fail(f"{CLAUDE_MARKETPLACE}: expected exactly one `{PLUGIN}` plugin entry, found {len(entries)}")
        else:
            entry = entries[0]
            names[f"{CLAUDE_MARKETPLACE} plugins[]"] = entry.get("name")
            versions[f"{CLAUDE_MARKETPLACE} plugins[]"] = entry.get("version")
            descriptions[f"{CLAUDE_MARKETPLACE} plugins[]"] = entry.get("description")
            if entry.get("source") != "./":
                fail(f"{CLAUDE_MARKETPLACE}: source must be ./ (the repository root is the plugin), got {entry.get('source')!r}")
            if not (ROOT / CLAUDE_PLUGIN).is_file():
                fail(f"{CLAUDE_MARKETPLACE}: source ./ has no {CLAUDE_PLUGIN}")
    if codex_market is not None:
        entries = [p for p in codex_market.get("plugins", []) if isinstance(p, dict) and p.get("name") == PLUGIN]
        if len(entries) != 1:
            fail(f"{CODEX_MARKETPLACE}: expected exactly one `{PLUGIN}` plugin entry, found {len(entries)}")
        else:
            names[f"{CODEX_MARKETPLACE} plugins[]"] = entries[0].get("name")
            source = entries[0].get("source") or {}
            if source.get("source") != "local" or source.get("path") != "./":
                fail(f"{CODEX_MARKETPLACE}: source must be {{source: local, path: ./}}, got {source!r}")
            if not (ROOT / CODEX_PLUGIN).is_file():
                fail(f"{CODEX_MARKETPLACE}: path ./ has no {CODEX_PLUGIN}")

    check_equal("name", names, PLUGIN)
    check_equal("version", versions, next((v for v in versions.values() if v), None))
    if not all(re.fullmatch(r"\d+\.\d+\.\d+", str(v) or "") for v in versions.values()):
        fail(f"version must be MAJOR.MINOR.PATCH in every manifest, got {versions}")
    check_equal("description", descriptions, skill_description)


def check_references() -> None:
    skill_path = ROOT / SKILL_MD
    if not skill_path.is_file():
        return
    skill_text = skill_path.read_text(encoding="utf-8")
    linked = set(re.findall(r"\]\((references/[^)#\s]+)\)", skill_text))
    for rel in sorted(linked):
        if not (ROOT / SKILL_DIR / rel).is_file():
            fail(f"{SKILL_MD}: linked reference {rel} does not exist")
    on_disk = {f"references/{p.name}" for p in (ROOT / REFERENCES).glob("*.md")} if (ROOT / REFERENCES).is_dir() else set()
    for rel in sorted(on_disk - linked):
        fail(f"{SKILL_DIR / rel}: not linked from the {SKILL_MD} routing table")
    for required in ("gestures-and-ax", "scenarios-and-logs", "webinspector-and-sensors", "physical-devices", "known-issues"):
        if f"references/{required}.md" not in on_disk:
            fail(f"{REFERENCES / (required + '.md')}: missing")
    # Links between reference documents.
    for doc in sorted((ROOT / REFERENCES).glob("*.md")) if (ROOT / REFERENCES).is_dir() else []:
        for target in re.findall(r"\]\(([^)#\s]+\.md)\)", doc.read_text(encoding="utf-8")):
            if not target.startswith(("http://", "https://")) and not (doc.parent / target).resolve().is_file():
                fail(f"{doc.relative_to(ROOT)}: broken link {target}")


def check_error_table() -> None:
    """Every pattern in the SKILL.md `## Errors` table must still be produced by the Swift sources."""
    skill_path = ROOT / SKILL_MD
    if not skill_path.is_file():
        return
    section = re.search(r"^## Errors\n(.*?)(?=^## |\Z)", skill_path.read_text(encoding="utf-8"), re.S | re.M)
    if not section:
        fail(f"{SKILL_MD}: `## Errors` section missing")
        return
    patterns = [m.group(1) for m in re.finditer(r"^\| `([^`]+)`(?: \(.*?\))? \|", section.group(1), re.M)]
    if not patterns:
        fail(f"{SKILL_MD}: `## Errors` table has no patterns")
        return
    source_roots = [ROOT / "Sources"]
    env_gk = os.environ.get("GESTUREKIT_PATH")
    if env_gk and Path(env_gk, "Sources").is_dir():
        source_roots.append(Path(env_gk, "Sources"))
    elif (ROOT.parent / "GestureKit" / "Sources").is_dir():
        source_roots.append(ROOT.parent / "GestureKit" / "Sources")
    elif (ROOT / ".build" / "checkouts" / "GestureKit" / "Sources").is_dir():
        source_roots.append(ROOT / ".build" / "checkouts" / "GestureKit" / "Sources")
    swift_files = sorted({p.resolve() for r in source_roots if r.is_dir() for p in r.rglob("*.swift")})
    sources = "\n".join(p.read_text(encoding="utf-8", errors="replace") for p in swift_files)
    for pattern in patterns:
        for fragment in (f.strip() for f in re.split(r"\.\*", pattern)):
            if fragment and fragment not in sources:
                fail(f"{SKILL_MD}: error pattern `{pattern}` is not produced by Sources/GestureKit (missing {fragment!r})")


def repository_files() -> list[Path]:
    try:
        out = subprocess.run(
            ["git", "-C", str(ROOT), "ls-files", "-z", "--cached", "--others", "--exclude-standard"],
            check=True, capture_output=True,
        ).stdout.decode("utf-8")
        return [ROOT / name for name in out.split("\0") if name]
    except (OSError, subprocess.CalledProcessError):
        skip = {".git", ".build", "node_modules"}
        return [p for p in ROOT.rglob("*") if p.is_file() and not skip.intersection(p.relative_to(ROOT).parts)]


def check_forbidden_identifiers() -> None:
    scanned = 0
    for path in repository_files():
        rel = path.relative_to(ROOT)
        lowered_name = str(rel).lower()
        for word in FORBIDDEN:
            if word in lowered_name:
                fail(f"{rel}: file name contains a forbidden identifier")
        if not path.is_file() or path.suffix.lower() not in TEXT_SUFFIXES or path.stat().st_size > MAX_SCAN_BYTES:
            continue
        try:
            text = path.read_text(encoding="utf-8").lower()
        except UnicodeDecodeError:
            continue
        scanned += 1
        for number, line in enumerate(text.split("\n"), 1):
            for word in FORBIDDEN:
                if word in line:
                    fail(f"{rel}:{number}: forbidden identifier found")
    if scanned == 0:
        fail("forbidden-identifier scan found no text files; is this a repository checkout?")


def main() -> int:
    check_manifests()
    check_references()
    check_error_table()
    check_forbidden_identifiers()
    if errors:
        print(f"validate_plugin: {len(errors)} problem(s)")
        for message in errors:
            print(f"  - {message}")
        return 1
    print("validate_plugin: OK (manifests, skill parity, references, error table, identifier scan)")
    return 0


if __name__ == "__main__":
    sys.exit(main())

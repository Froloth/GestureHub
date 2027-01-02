#!/usr/bin/env python3
"""Enforce docs/unified/ARCHITECTURE.md against manifests and source imports."""
import json
import re
import subprocess
import sys
from pathlib import Path

root = Path(__file__).resolve().parents[1]
layers = {
    "base": "HubCatalog HubCore HubInput HubIPC HubMCP HubCLI HubApproval TerminalDriver TerminalUI",
    "sim": "SimBridge GestureCore SimulatorEngine SimulatorCoordination SimulatorTurbo PhysicalDeviceKit "
           "WebInspectorKit GestureAutomationServer GestureKit SimulatorStageUI ViewInspector GestureStageKit",
    "mac": "MacControl",
    "browser": "BrowserKit ABCore ABProtocol ABReader ABSystem ABCDP ABChromium ABDaemon ABClient ABWebKit ABTUI "
               "AutomatedChromeCLI HubDaemon HubRemote ABRemote",
    "panel": "SimulatorPanel MacPanel BrowserPanel BrowserHub MenuDesign ABPortal",
    "top": "GestureHub gesturectl HubList HubServer browserctl agent-test-server",
    "support": "ABFixtureServer ab-fake-browser lease-probe",
}
owner = {target: layer for layer, names in layers.items() for target in names.split()}
owner.update({name: "base" for name in """
SwiftailCertificates SwiftailLoopback SwiftailPairing Swiftail SwiftailBase SwiftailControl SwiftailCrypto SwiftailDERP SwiftailEngine SwiftailHTTP2
SwiftailIO SwiftailMagicsock SwiftailNetstack SwiftailTKA SwiftailWireGuard
""".split()})
allowed = {
    "base": {"base"}, "sim": {"base", "sim"}, "mac": {"base", "mac"}, "browser": {"base", "browser"},
    "panel": {"base", "sim", "mac", "browser", "panel"},
    "top": {"base", "sim", "mac", "browser", "panel", "top"},
    "support": {"base", "browser", "mac", "sim", "support"},
    "test": set(layers),
}
# Local module edges are narrower than the general layer for these targets.
local = {
    "HubCatalog": set(), "HubCore": set(), "TerminalUI": set(), "ABRemote": set(),
    "SimulatorPanel": {"GestureKit", "GestureStageKit", "HubCore"},
    "MacPanel": {"MacControl", "HubCore"},
    "BrowserPanel": {"BrowserKit", "ABPortal", "MenuDesign", "HubCore"},
}
frameworks = {"ABRemote": {"Foundation", "CryptoKit"}, "HubCatalog": {"Foundation"}}
# Temporary edges into external products. Delete entries along with their callers.
external = {}
imports = re.compile(r"(?m)(?:^|;)\s*(?:@\w+(?:\([^)]*\))?\s+)*"
                     r"(?:(?:public|package|internal|private|fileprivate)\s+)?import\s+"
                     r"(?:(?:typealias|struct|class|enum|protocol|let|var|func)\s+)?(\w+)|"
                     r"^\s*(?:@import\s+|#(?:import|include)\s*[<\"])(\w+)")
manifest = json.loads(subprocess.check_output(
    ["swift", "package", *sys.argv[1:], "describe", "--type", "json"], cwd=root))
issues = []
remotes = {d["identity"] for d in manifest["dependencies"]}
if remotes:
    issues.append(f"unexpected direct dependencies: {sorted(remotes)}")
targets = {target["name"]: target for target in manifest["targets"]}
for name, target in targets.items():
    source = "test" if target["type"] == "test" else owner.get(name)
    if source not in allowed:
        issues.append(f"unclassified target {name}")
        continue
    edges = set(target.get("target_dependencies", [])) | set(target.get("product_dependencies", []))
    if name in frameworks and edges:
        issues.append(f"{name} must have no dependencies: {sorted(edges)}")
    directory = root / target["path"]
    for rel in target["sources"]:
        path = directory / rel
        if path.suffix in (".swift", ".m", ".mm", ".c", ".h"):
            code = re.sub(r"/\*.*?\*/", " ", path.read_text(), flags=re.S).replace(chr(96), "")
            edges.update(a or b for a, b in imports.findall(code))
    for dest in sorted(edges):
        if name in frameworks and dest not in frameworks[name]:
            issues.append(f"{name} -> {dest}")
        elif name == "HubServer" and dest in {"GestureHub", "gesturectl", "browserctl"}:
            issues.append(f"{name} -> {dest}")
        elif dest in owner and name in local and dest not in local[name]:
            issues.append(f"{name} -> {dest}")
        elif dest in targets and owner.get(dest) not in allowed[source]:
            issues.append(f"{name} -> {dest}")
        if dest.startswith(("NIO", "ArgumentParser")) and dest not in external.get(name, set()):
            issues.append(f"{name} -> {dest} is not a stage 1 exception")
if issues:
    sys.exit("\n".join(issues))
print(f"Layer check passed for {len(targets)} targets (including tests and support).")

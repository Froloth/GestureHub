"""Static checks of the window kinds and the one menu bar item. A live test of them needs a person's screen."""
from pathlib import Path
import re

app = Path("Sources/GestureHub")
sources = {path.name: path.read_text() for path in app.glob("*.swift")}
scenes = sources["GestureHubApp.swift"].split("var body: some Scene {", 1)[1].split("\n    }\n", 1)[0]
kinds = re.search(r"enum WindowKind: .*?\n    case (.+)", sources["WindowKind.swift"])[1].split(", ")
assert kinds == ["simulator", "mac", "browser"], kinds
for kind in kinds:
    assert scenes.count(f"id: WindowKind.{kind}.sceneID") == 1, f"scene of {kind}"
assert scenes.count(".restorationBehavior(restoresWindows ? .automatic : .disabled)") == len(kinds), "restoration"
assert scenes.count(".defaultLaunchBehavior(launchKind == .") == len(kinds), "first window"
assert "NSWindow.allowsAutomaticWindowTabbing = false" in sources["GestureHubApp.swift"], "tabs"
everything = "\n".join(sources.values())
assert len(re.findall(r"\bMenuBarExtra \{", everything)) == 1 and "NSStatusBar.system" not in everything, "one menu bar item"
assert everything.count("openWindow(id:") == len(kinds), "one way to open a window"
assert "WebKitWindow.owns(" in sources["WorkspaceCoordinator.swift"], "a visible WebKit session is a browser window"
name = re.search(r'prefix = "(.+?)"', Path("Sources/BrowserPanel/WebKitWindow.swift").read_text())[1]
made = [path for path in Path("Sources").glob("*/**/*.swift") if f'NSUserInterfaceItemIdentifier("{name}" +' in path.read_text()]
assert len(made) == 1, f"the window named {name}: {made}"
print("PASS window kinds and menu bar item")

panels = Path("MacPilot/mac-computer-use/skills/mac-computer-use/scripts/mac-cu-src")
for name, count in [("Guides.swift", 1), ("TutorOverlay.swift", 2)]:
    text = (panels / name).read_text()
    assert text.count("[.borderless, .nonactivatingPanel]") == count, name
    assert len(re.findall(r"level = (?:\.floating|NSWindow\.Level\(rawValue: NSWindow\.Level\.floating)", text)) == count, name
assert "alert.window.level = .floating" in (panels / "MCPHandler.swift").read_text(), "approval"
print("PASS guide, tutor and approval stay floating")

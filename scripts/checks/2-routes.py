"""Check the server call sites whose live paths require a booted simulator."""
from pathlib import Path
import re

root = Path("Sources/GestureAutomationServer")
server = (root / "GestureMCPServer.swift").read_text()
web = (root / "GestureWebHub.swift").read_text()
for operation in ("launchWithConsolePTY", "streamAppLogs"):
    call = server.split("try c." + operation + "(", 1)[1].split("onLine:", 1)[0]
    assert "cancel: cancel" in call, operation
for action in ("env", "restart"):
    block = web.split(f'case "{action}":', 1)[1].split('case "', 1)[0]
    assert re.search(r'defer\s*\{[^\n]*discardController', block), action
    assert block.index("defer") < block.index("controller(for:"), action
print("PASS log cancellation and restart cleanup wiring")

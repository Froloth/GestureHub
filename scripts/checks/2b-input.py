#!/usr/bin/env python3
"""Source rules of stage 2b for the simulator engine.

- A function that sleeps takes `cancel` and gives it to the sleep. A function that waits for a semaphore, a condition or a
  group takes `cancel`.
- Input reaches a device only through `DeviceController.post`, so its calls are in DeviceController.swift, or in the block of
  one of its functions that refuse it after `closeInput()`.
- A child of a controller starts only behind its `SpawnGate`: no direct start in the files of the controller, in a function
  that has a `gate` or a `controller`, or in an extension of the runner.
"""
from pathlib import Path
import re
import sys

FOLDERS = ("Sources/SimulatorEngine", "Sources/SimulatorTurbo")
SLEEPS = {
    "Runner.swift:sleep": "the sleep that reads the flag, at least every 10 ms",
    "SimulatorDiagnostics.swift:recordVideo": "reads the flag every 0.1 s and must then let simctl finish the movie",
    "SimulatorTurbo.swift:stop": "waits at most 5 s for simctl to finish the movie; cutting it loses the recording",
}
WAITS = {
    "DeviceCatalogStore.swift:fetch": "a download with a time limit of its own; no input",
    "DeviceLibrary.swift:runBlocking": "creation of a device; no input",
    "InputGate.swift:run": "the end of a child, which closing must not stop",
    "SimHIDDispatcher.swift:next": "one answer of the helper: part of the event in progress, at most the given timeout",
    "SimulatorXPC.swift:sendVendorDeviceControl": "one device control in progress, at most 2 s",
}
BYPASSES = {
    "SimulatorTurbo.swift:perform": "the session form of SimulatorBiometrics stays until its callers pass a controller",
}
GATE = "DeviceController.swift"
CONTROLLER = {GATE, "DeviceControls.swift", "DeviceKeyboard.swift", "DeviceSettings.swift", "Foldable.swift", "Runner.swift",
              "SimHIDDispatcher.swift", "VisionInput.swift"}
GUARDS = ("postKeyboardSetting", "whileInputOpen")

SLEEP = re.compile(r"(?<!func )(?:\bThread\.sleep|\bTask\.sleep|\b[un]?(?:nano)?sleep|\.sleep)\s*\(")
WAIT = re.compile(r"\b\w+\.wait\s*\(")
# By the name of the call, whatever the session is called.
INPUT = re.compile(r"\.(?:sendTouches|sendHIDUsagePage|sendKeyUsage|sendDigitalCrownDelta|sendDigitalDialDelta|sendDialPressDown"
                   r"|sendVisionCameraPosition|sendVisionGazeOrigin|postDarwinNotification|setHardwareKeyboardConnected"
                   r"|setKeyboardLanguage)\b|\bsession[?!]?\.send\s*\(|\badapter\.perform\s*\(|\bSimulatorXPC\.sendVendorDeviceControl\s*\("
                   r"|(?:\bdispatcher[?!]?|\bSimHIDDispatcher\([^\n]*\))\.(?:send|touch|hinge|releaseKeyboard|resetKeyboardKeys)\s*\(")
COMMAND = re.compile(r"\bShell\.run\b|\b(?:task|proc|process)\.run\s*\(")


def blank(source):
    """The source without comments and string literals, at the same offsets."""
    token = re.compile(r'//[^\n]*|/\*.*?\*/|#"""(?:.|\n)*?"""#|"""(?:.|\n)*?"""|"(?:\\\((?:[^()"\n]|"[^"\n]*"|\([^()]*\))*\)|\\.|[^"\\\n])*"', re.S)
    return token.sub(lambda m: re.sub(r"[^\n]", " ", m.group()), source)


def closing(text, start, pair):
    depth = 0
    for index in range(start, len(text)):
        if text[index] == pair[0]:
            depth += 1
        elif text[index] == pair[1]:
            depth -= 1
            if depth == 0:
                return index
    return len(text)


def functions(text):
    """(name, parameters, start and end of the body) of each function."""
    for match in re.finditer(r"\bfunc\s+(\w+)\s*(?:<[^>]*>)?\s*\(", text):
        end = closing(text, match.end() - 1, "()")
        brace = text.find("{", end)
        if brace >= 0:
            yield match.group(1), text[match.end():end], brace, closing(text, brace, "{}")


def blocks(text, pattern):
    """Start and end of each block that follows the pattern."""
    for match in re.finditer(pattern, text):
        brace = text.find("{", match.end() - 1)
        if brace >= 0:
            yield brace, closing(text, brace, "{}")


def check(name, source, used):
    text = blank(source)
    known = list(functions(text))
    guarded = list(blocks(text, r"\b(?:%s)\s*\{" % "|".join(GUARDS)))
    runner = list(blocks(text, r"\bextension\s+GestureRunner\b"))
    problems = []

    def around(offset):
        return [item for item in known if item[2] < offset < item[3]]

    def report(offset, rule):
        problems.append(f"{name}:{text.count(chr(10), 0, offset) + 1}: {rule}")

    for match in SLEEP.finditer(text):
        outer = around(match.start())
        listed = [key for key in (f"{name}:{item[0]}" for item in outer) if key in SLEEPS]
        if listed:
            used.update(listed)
            continue
        call = text[match.start():closing(text, match.end() - 1, "()") + 1]
        if not any(re.search(r"\bcancel\s*:", item[1]) for item in outer):
            report(match.start(), f"{outer[-1][0] if outer else 'code'} sleeps without a `cancel` parameter")
        elif not re.search(r"\bcancel:\s*cancel\b", call):
            report(match.start(), "a sleep does not get the flag")
    for match in WAIT.finditer(text):
        outer = around(match.start())
        listed = [key for key in (f"{name}:{item[0]}" for item in outer) if key in WAITS | SLEEPS]
        used.update(listed)
        if not listed and not any(re.search(r"\bcancel\s*:", item[1]) for item in outer):
            report(match.start(), f"{outer[-1][0] if outer else 'code'} waits without a `cancel` parameter")
    for match in INPUT.finditer(text):
        keys = [f"{name}:{item[0]}" for item in around(match.start())]
        listed = [key for key in keys if key in BYPASSES]
        used.update(listed)
        if name != GATE and not listed and not any(start < match.start() < end for start, end in guarded):
            report(match.start(), "input that does not go through DeviceController.post")
    for match in COMMAND.finditer(text):
        owned = any(re.search(r"\b(?:gate|controller)\s*:", item[1]) for item in around(match.start()))
        if name in CONTROLLER or owned or any(start < match.start() < end for start, end in runner):
            report(match.start(), "a child of a controller that does not start behind its gate")
    return problems


def self_test():
    bad = {
        "a.swift": ("func a(hold: Double) { Thread.sleep(forTimeInterval: hold) }", 1),
        "b.swift": ("func b(cancel: CancellationFlag?) { GestureRunner.sleep(for: 1, cancel: nil) }", 1),
        "c.swift": ("func c(cancel: CancellationFlag?) { func d() { GestureRunner.sleep(for: 1, cancel: cancel) }; d() }", 0),
        "d.swift": ('func d() { print("Thread.sleep(1)") } // usleep(1)', 0),
        "e.swift": ("func e() { try session.sendKeyUsage(4, down: true) }", 1),
        "f.swift": ("func f() { try SimHIDDispatcher(udid: u, gate: g).send(page: 7, usage: 4, down: true) }", 1),
        "DeviceSettings.swift": ("func g() { try Shell.run(path, []) }", 1),
        "h.swift": ("func h() { usleep(5) }", 1),
        "i.swift": ("func i() { done.wait() }", 1),
        "j.swift": ("func j(cancel: CancellationFlag?) { while !done.wait(timeout: .now() + 0.02) {} }", 0),
        "k.swift": ("func k() { try run(.wait(1), cancel: nil) }", 0),
        "l.swift": ("func l() { try device.session.sendTouches(p, phase: .began, edge: .none) }", 1),
        "m.swift": ("func m() { try whileInputOpen { adapter.perform(a, element: e) }; adapter.perform(a, element: e) }", 1),
        "n.swift": ("func n(controller: DeviceController) { try Shell.run(path, []) }", 1),
        "o.swift": ("func o(udid: String) { try Shell.run(path, []) }", 0),
        "p.swift": ("extension GestureRunner { func p() { try task.run() } }", 1),
    }
    for name, (source, count) in bad.items():
        found = check(name, source, set())
        if len(found) != count:
            sys.exit(f"The check itself is wrong for {name}: {found}")


self_test()
used, problems = set(), []
files = [path for folder in FOLDERS for path in sorted(Path(folder).glob("*.swift"))]
for path in files:
    problems += check(path.name, path.read_text(), used)
problems += [f"{key}: this exception is not needed" for key in sorted({*SLEEPS, *WAITS, *BYPASSES} - used)]
print("\n".join(problems) or f"Input rules hold in {len(files)} files")
sys.exit(bool(problems))

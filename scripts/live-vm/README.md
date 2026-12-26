# Live tests in a virtual machine

Steps with real input run in a macOS virtual machine, never in the owner's session. The host runner sends no input to the host. It acts in the guest through VMPal's command line, as hardware events.

| Part | What it is |
| --- | --- |
| `kit.py` | Host runner: copies the kit in, runs the steps, acts as the person, keeps results, shuts the machine down. |
| `build.py` | Compiles the driver, the two fixture apps and the UI probes of one source tree. |
| `driver/` | Runs in the guest. Persistent MCP clients, fixture logs, the local page server, the steps. |
| `fixture/` | `KitX` and `KitY`: one disposable AppKit app that logs input, AX actions, focus and values. |
| `web/` | Local page with an event log for the browser steps. |
| `guest-setup.sh` | Guest set-up that needs no person. |

## Run

```sh
export LIVE_VM=<VM id>
B=$(eyebuild dir live-kit)
eyebuild run live-kit -- python3 -B scripts/live-vm/build.py --probe-source <tree>/MacPilot --out "$B/kit"

# The original mac-cu 3.3.0 (rehearsal)
python3 -B scripts/live-vm/kit.py run --kit "$B/kit" --mac-cu <original mac-cu.app>
# A candidate. --mac-cu keeps the original beside it for step 2.
python3 -B scripts/live-vm/kit.py run --kit "$B/kit" --mac-cu <original mac-cu.app> \
    --app <GestureHub.app> --extension <tree>/MacPilot/mac-computer-use/skills/mac-computer-use/chrome-extension

python3 -B scripts/live-vm/kit.py run … --step 4 --step signals   # some steps
python3 -B scripts/live-vm/kit.py run … --fault double            # planted fault: double | losekeyup
python3 -B scripts/live-vm/kit.py compare A/results.json B/results.json
```

- Each step is `pass`, `partial` (some checks did not run), `fail` or `not run`. A step with no passed check never passes.
- `results.json`, one log for each step, and for a failed step a screenshot and the fixture logs are in `results-*/` beside `--kit`.
- `run` shuts the machine down at the end unless `--keep-running` is given.
- A run of all steps takes about 7 minutes after the boot. Put it under the build lock of the Mac (`eyebuild run live-kit -- …`) when timing jobs must not run beside it.
- The machine does not boot while less than `LIVE_VM_MIN_FREE_MEMORY` percent (default 35) of memory is free (`memory_pressure -Q`). It does not boot, and no further step starts, while a job of `LIVE_VM_NOT_WHILE` (default `gates`) holds the build lock. A run that stops for this reason shuts the machine down and exits with status 2. Run the remaining steps with `--step`.
- The screen and input tools need the window of the machine. The runner opens it with `vmpal show` and reports the front application of the host before and after.
- `front` checks which app is in front after a background act. `keyups` sends shortcuts in TextEdit and Chrome, with the Korean 2-set source too. It also checks both behind another app through `gesturectl mcp`: the answer says which command is off there, and the foreground does it with the receipt.
- `update` needs a second build of the candidate, with another build number, at `~/livekit/update/GestureHub.app` in the guest.
- `display` puts the display to sleep while an approval waits. `lock` locks the screen and leaves it locked: revert the machine afterwards.
- `--hold-own-reads` records the checks that read GestureHub itself as not run. Use it while such a read ends the app.
- Steps `launch`, `3a` and `guidefull` remove grants of the tested product. They are last. Revert to the snapshot `ready` afterwards.
- The driver runs a step only in a virtual machine (`kern.hv_vmm_present`). A step makes the product send real input and rewrites its saved approvals.

## Set-up, once

`kit.py setup --kit … --mac-cu …` installs the fixtures, the original mac-cu, the native messaging manifest and Google Chrome (from Google, signature checked), and turns the screen saver off. Then a person does this in the guest, with the machine started:

1. System Settings > Lock Screen: set "Turn display off … when inactive" to Never.
2. Permissions of **mac-cu** and **VMPal Tools** (the driver and the probes run under it); for a candidate, of **GestureHub** too. On macOS 27:
   - Privacy & Security > Accessibility opens "System & App Protection Override". Add the app with "+", choose "Override System Protections", confirm each card and type the account password. In a macOS before 27, turn the app on in Accessibility.
   - Privacy & Security > Screen & System Audio Recording: turn the app on.
3. Chrome, first start: leave both boxes unchecked and stay signed out. View > Developer > Allow JavaScript from Apple Events.
4. `chrome://extensions`: Developer mode on, Load unpacked, `~/Library/Application Support/mac-cu/chrome-extension`.
5. The first Apple Events call asks to let mac-cu (or GestureHub) control Chrome: Allow.

Check with `driver --trust`: both values are `true`. Then shut down and take the snapshot `ready`.

macOS asks from time to time whether VMPal Tools, mac-cu or GestureHub may "bypass the system private window picker". That panel covers the middle of the screen. The driver presses its Allow button, and it fails a step while any other system panel is open. Allow it for each of them before you take `ready`.

## By hand, with a candidate

- **Logout** (step 6): start a long `act` on KitX, choose Log Out, sign in, and read `~/livekit/run/KitX.jsonl`: each `keyDown` and `mouseDown` has its `keyUp` or `mouseUp`.
- **Preferences** (step 13): `scripts/run-dev.sh` needs a checkout in the guest. The kit does not copy one.

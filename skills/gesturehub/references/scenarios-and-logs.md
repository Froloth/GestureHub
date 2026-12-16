# Apps, settings, scenarios, logs and the device library

## `app` (needs `token`)

| action | Arguments | Notes |
| --- | --- | --- |
| `launch` | `bundle_id` | Waits for the launch animation to finish |
| `terminate` | `bundle_id` | |
| `install` | `path` to a `.app` | |
| `open_url` | `url` | Deep links too |
| `location` | `latitude`, `longitude` | |
| `push` | `bundle_id`, `payload` (APNs JSON string) | Ask the user before pushing to a real app |
| `privacy` | `service` (photos, camera, location…), `bundle_id`, `grant` | |
| `status_bar` | `enabled` | true pins 9:41, full battery; false clears |
| `ui_get` | | Appearance, content size, increase contrast |
| `ui_appearance` / `ui_content_size` / `ui_contrast` | `mode` light/dark / `size` / `enabled` | |
| `photos` | `paths` (images or videos) | Adds to the Photos library in batches |
| `scenario` | `path` to a GestureHub scenario JSON | Returns `failures` and per-step results |
| `sensor_replay` | `bundle_id`, `timeline` | See webinspector-and-sensors |

`launch` and `open_url` accept `describe: true`.

## Logs: `inspect` `logs`

`bundle_id`, `seconds` (default 3, max 15), `filter` (substring), `debug` (include debug level), `console: true`
(relaunch the app with a console PTY to capture stdout/stderr; terminates the app afterwards). Output stops at 200 lines.
The call blocks while it collects, so it cannot watch a later action. Run `logs` right after the action that should
log, or use `console: true` to capture a fresh launch from the start.

## Scenarios

A scenario is JSON with `name` and `steps` (gesture, wait, button, text, launchApp, expectScreen, captureScreenshot…).
`app` `scenario` `{path}` runs one and returns `failures` and per-step `n`, `status`, `summary`, `message`.
`expectScreen` compares against baseline images in `<scenario>.baselines/` next to the scenario file; a missing
baseline is recorded on the first run.

CLI equivalents (run `gesturectl --help` for the full list):

| Command | Does |
| --- | --- |
| `gesturectl example demo.json` | Writes a starter scenario for the GestureLab test app |
| `gesturectl run demo.json [--junit report.xml] [--artifacts DIR] [--update-baselines] [--all-devices]` | Runs it as a test; `--update-baselines` re-saves baselines from the current screen |
| `gesturectl export-xctest demo.json [--bundle ID] [--out File.swift]` | Exports XCUITest code |
| `gesturectl logs <bundle> [--seconds 3] [--filter word] [--debug]`, `gesturectl console <bundle> [--seconds 10] [--filter word]` | Same as `inspect` `logs` and `logs` with `console: true` |

Operating commands need a lease; without `--lease` (or `GESTUREHUB_LEASE`) the CLI takes a short one and waits up to
`--wait` seconds (default 30) for a busy device.

## `library` (no lease)

| action | Arguments |
| --- | --- |
| `runtimes` | `available: true` lists downloadable runtimes; `include_beta` |
| `device_types` | `family`, `runtime` |
| `create_device` | `name`, `device_type`, `runtime`, `boot` |
| `install_runtime` | `platform` (iOS, watchOS, tvOS, visionOS), `build`, `dry_run`; returns `job_id` (several GB, runs in background) |
| `job_status` / `cancel_job` | `job_id` |
| `catalog` | `device_type` resolves the device profile (buttons, crown, hinge) |
| `update_catalog` | Fetch the remote device catalog |

Prefer reusing a booted device over creating one; check `device` `budget` first.

## Turbo runtime, network mocking, profiler, snapshots & Web Hub (CLI)

| Command | Does |
| --- | --- |
| `gesturectl freeze` / `thaw` / `frozen [--json]` | Instant 0.0% CPU `SIGSTOP` pause and `<10 ms` wake |
| `gesturectl telemetry [--json]` / `ps [--sort cpu]` | Fleet RAM/CPU telemetry and guest `launchd_sim` process tree |
| `gesturectl profile <bundle_or_pid> [--secs 5] [--format speedscope] [--out trace.json]` | CPU sampling profiler exporting `speedscope.app` / Gecko JSON |
| `gesturectl net capture <bundle> <on\|off> [--relaunch]` | Proxy-free in-process `URLSession` HTTP/HTTPS capture (no MITM cert) |
| `gesturectl net mock-add <url> [--status 503] [--body STR] [--latency ms] [--fail offline\|timeout\|dns\|reset\|tls]` | Deterministic API & network failure mocking; inspect with `net log`, clear with `net mock-clear` |
| `gesturectl saved save <name> [--replace]` / `restore <name> [--boot]` | Instant APFS Copy-on-Write simulator state snapshots |
| `gesturectl app-cache install <App.app> --if-changed` | `<5 ms` Mach-O `LC_UUID` check; skips reinstall when binary slices are unchanged |
| `gesturectl env [--appearance dark] [--language ko-KR] [--timezone Asia/Seoul]` | Batch deterministic test environment configuration |
| `gesturectl compare --baseline base.png [--diff diff.png] [--json]` | Zero-copy pixel regression diff |
| `gesturectl serve [start\|status\|link] [--port 8080] [--lan] [--control] [--ttl 30m]` | Live browser Web Hub, expiring share links and HTTP `/api/mcp` for `scripts/gesturectl-remote` on Linux/Windows |

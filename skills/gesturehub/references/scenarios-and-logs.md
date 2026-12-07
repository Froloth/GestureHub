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
Create a starter with `gesturectl example demo.json`; export to XCUITest with `gesturectl export-xctest`.
`expectScreen` compares against baselines next to the scenario file.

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

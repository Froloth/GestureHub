# Web views and sensor replay

## `webinspector` (no lease, no Safari)

Reaches WKWebView and Safari pages in booted simulators (`webinspectord_sim`) and USB devices (lockdown, needs a
trusted pairing). The app must mark its web view inspectable (`isInspectable = true` on iOS 16.4+ for release builds).

1. `list` (optional `device`): devices and pages with `ref` (`connection/app/page`), title and URL.
2. Act on exactly one page, picked by `device`, `app` and `page` substrings, or `page` = an exact `ref`.

| action | Arguments | Result |
| --- | --- | --- |
| `eval` | `code`, `await` (wait for a Promise) | JSON text of the value; not redacted, you chose the expression |
| `navigate` | `url` | |
| `reload` | | |
| `screenshot` | | Viewport image (JPEG) |
| `console` | `seconds` (default 5, 0.5-60), `reload`, `url` | Messages collected during the window |
| `network` | same + `headers`, `bodies` (XHR/Fetch bodies, 500 chars) | Requests, responses, failures |
| `cookies` | `name` filter, `values` | Values hidden unless `values: true` |

Redaction: Authorization, Cookie, Set-Cookie and token/secret/session-like headers, URL query and fragment secrets
(also in Location and Referer), URL passwords and secret-looking JSON keys show as `<hidden>`. Ask the user before
`values: true` or running JS that reads storage.

If nothing is listed: the simulator is not booted, the page is not inspectable, or the USB device is not trusted.

## Sensor replay

A test app embeds the MIT `SensorReplay` package (`Packages/SensorReplay`). GestureHub stages a timeline file in the
app's `Documents`; the SDK claims it (`.ready` → `.claim`), replays it and deletes it.

- Simulator: `app` `{action: "sensor_replay", token, bundle_id, timeline}`. The device must be leased by you.
- Physical: `physical` `{action: "sensor_replay", bundle_id, timeline}` on the allowed device.
- `timeline` is inline JSON or a file path. Limits: 16 MiB, 1-100000 events, monotonic `offsetMs` up to 24 h,
  channels `motion`, `workout`, `location`, `microphone`, `camera` (schema: `Packages/SensorReplay/Sources`).
- The reply is a receipt with the staged path, byte count, event count and duration. The file is written without
  following symlinks and verified by reading it back before `.ready` appears.

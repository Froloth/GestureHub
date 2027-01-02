# Web pages in the unified v4 browser

GestureHub v4 serves a single unified `browser` tool backed by Chromium with persistent named profiles (`shop`, `youtube`, etc.) shared live with `browserctl tui`, `browserctl portal`, and `browserctl remote serve`.

Check actions, parameters, and limits with `help {"tool":"browser"}` or `help {"tool":"browser","action":"read"}`.
A page in a simulator or on a real device uses [webinspector-and-sensors](webinspector-and-sensors.md).

## Persistent profiles and session lifecycle

- Pass `profile` (for example `"profile":"shop"` or `"profile":"youtube"`) to reuse a persistent profile that keeps cookies, IndexedDB, localStorage, and agent bookmarks across idle teardown.
- Each persistent profile allows at most one active Chromium session at a time. Concurrent callers serialize through the daemon queue.
- Idle sessions close only the Chromium process while preserving the profile and journal; the next `open` or `read` call transparently resumes them.
- Start a session explicitly with `browser {"action":"session_open","profile":"shop"}`, list sessions with `browser {"action":"session_list"}`, or close with `browser {"action":"session_close","profile":"shop"}`.

## Core loop (single `@eN` ref namespace)

1. **Open:** `browser {"action":"open","profile":"shop","url":"https://example.org/"}`.
2. **Read:** `browser {"action":"read","profile":"shop","view":"reader","focus":true}`.
   - Default `view` is `"reader"` with `focus` enabled (header/nav chrome folded) plus interactive `@eN` refs, scroll geometry, open dialog, control lease, and `<video>`/`<audio>` summaries.
   - Request `"view":"semantic"` or `"view":"both"` when full accessibility rows are needed, and `"delta":true` to return only blocks/rows changed in the current generation.
   - Password and OTP values are never serialized.
3. **Act** with `@eN` refs (or `css=`, `text=`, `role=`): `click`, `fill`, `type`, `press` (supports `Return`, `Insert`, `F1`–`F12`), `select`, `hover`, `drag`, `scroll`, `upload`.
4. **Wait** for state, text, URL, load, JS predicate, or download: `browser {"action":"wait","target":"css=.spinner","state":"hidden"}`.
5. **Tabs & dialogs:** `tabs`, `select_tab`, `close_tab`, and `dialog` (`status`, `accept`, `dismiss`).

## Rich media, feeds, and hybrid downloads

- **Media control:** `browser {"action":"media","op":"status"}` (also `play`, `pause`, `seek`, `rate`, `volume`, `mute`).
- **Transcript & chapters:** `browser {"action":"transcript","lang":"ko"}` reads HTML5 `<track>`/WebVTT cues first and YouTube timedtext JSON3 tracks when present.
- **Keyframes:** `browser {"action":"frames","count":4}` seeks the video element and saves clipped PNG frames (up to 12) for multimodal inspection.
- **Feeds & comments:** `browser {"action":"feed","op":"load_more","expand":true,"max_items":20}` scrolls and expands safe `Show more` / `Read more` controls (never clicking cart, checkout, order, or sign-in actions), returning deduplicated blocks with whether more items remain and `cursor`.
- **Hybrid download:** `browser {"action":"download","op":"start","strategy":"auto"}`.
  - Direct files download via Chromium CDP (`strategy: "browser"`).
  - Adaptive DASH/HLS streams (YouTube, Vimeo, Twitch, and HLS or DASH streams) use local `yt-dlp` (+ `ffmpeg`) with a temporary 0600 Netscape cookie file scoped to the page origin that is always unlinked immediately on exit or cancellation.
  - Streams protected by DRM fail cleanly.

## Desktop parity and diagnostics

- **Capture & scripts:** `screenshot`, `pdf`, `js` (`main_world` optional), `network`, `response_body`, `har`, `console` (`list`, `clear`, `capture`), `trace`, `events`.
- **State & browser controls:** `cookies` (values stay masked in MCP; use `browserctl cookie list --show-values` only in the shell when authorized), `storage`, `permissions` (`grant`, `reset`, `geolocation`), `clipboard` (`read`, `write`), `emulate` (`viewport`, `ua`, `reset`), `route` (`add`, `list`, `remove`, `clear`), `history` (`tab` or read-only `profile` SQLite copy), and `bookmarks` (`list`, `add`, `remove` via atomic `0600` `ab-bookmarks.json`).

## Shopping safety and 3-channel human handoff

Search, filtering, variant selection, and cart preparation run autonomously. Crossing login, CAPTCHA, OTP/2FA, or final payment boundaries pauses the session with `human_required` and returns `details.handoff`:

- `channels.tui`: `browserctl tui --session <session> --takeover`
- `channels.portal`: `browserctl portal --session <session>`
- `channels.remote`: availability, paired device count, and `browserctl remote serve`

While a person holds control, stop sending writes and wait with `browser {"action":"wait_human_done"}`. Never bypass a gate or enter passwords/OTP codes on the person's behalf. After handback, call `read` again because earlier `@eN` refs are cleared.

## Shell commands

Every capability is also exposed via `browserctl` with `--json`, including commands available only in the shell such as `takeover`, `handback`, `tui`, `portal`, `remote serve`, `cookie set`, `storage set`, `fill --secret-env`, and `replay`. See [commands](../catalog/commands.md).

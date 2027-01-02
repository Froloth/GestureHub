# Terminal Browser v4: Agent-First Unified Browser Specification

Status: **active specification**, 2027-01-02.
Scope: Unified agent-facing browser contract for GestureHub (`browser` MCP tool + `browserctl` JSON CLI), built on `ABDaemon` (Chromium) and shared with human `browserctl tui`, `browserctl portal`, and `browserctl remote`.

---

## 1. Purpose and Locked Decisions

Orca bots and coding agents need every capability a desktop browser provides—including persistent signed-in sessions, shopping workflows, YouTube video viewing and downloading, and reading community posts/comments—without ever consuming raw TUI/ANSI output or colliding with the user's personal Chrome window.

The table below records the architectural decisions fixed during requirements alignment:

| # | Area | Decision |
| --- | --- | --- |
| 1 | Engine & runtime | Existing Chromium (`ABDaemon`) session layer, shared live with human `browserctl tui` |
| 2 | Agent representation | Structured JSON from `ABTUI`'s `ReaderDocument` and `SemanticTree` models (no ANSI/cell buffer) |
| 3 | Feature scope | Full union of desktop browser capabilities, including persistent signed-in workflows (shopping, YouTube video/download/posts) |
| 4 | Exposure & human UI | Unified inside GestureHub's existing `browser` MCP tool and `browserctl` JSON CLI; humans attach anytime via `browserctl tui` |
| 5 | Personal logins | Dedicated persistent named profiles (`shop`, `youtube`, etc.) initialized once by a human via TUI / Mac Portal / Mobile Remote |
| 6 | Rich media & feeds | General browser primitives **plus** high-level actions (`media`, `transcript`, `frames`, `feed`, `download`) to minimize Orca bot steps and tokens |
| 7 | Autonomy boundary | Autonomous through search, filtering, options, and cart; mandatory `human_required` gate at final payment, password, OTP, and CAPTCHA |
| 8 | Contract migration | Breaking v4 consolidation: single Reader/Semantic JSON + `@eN` ref system + unified action set (eliminating `element` vs `@eN` and `command` split) |
| 9 | Adaptive media download | Hybrid: browser session download for direct files/media; authenticated local `yt-dlp` + `ffmpeg` handoff for DASH/HLS platforms (e.g., YouTube) |
| 10 | Handoff & lifecycle | Unified 3-channel gate payload (`tui`, `portal`, `remote`); 1 active session per persistent profile (serialized write queue); idle teardown closes browser process while preserving profile and resume journal |

---

## 2. Architecture and Target Boundaries

### 2.1 Extracting `ABReader` from `ABTUI`

Today `ReaderDocument`, `ReaderBlock`, `ReaderBuilder`, `SemanticTree`, and `TreeRow` live in `Sources/ABTUI/` and import `TerminalUI` (see `Sources/ABTUI/ReaderDocument.swift`, `Sources/ABTUI/SemanticTree.swift`). The daemon (`ABDaemon` / `HubDaemon`) MUST NOT import `TerminalUI`.

Target split:

```
ABCore ──► ABProtocol ──► ABReader (pure Swift, Codable, zero TerminalUI)
                             ├──► ABTUI (TerminalUI rendering, keymaps, pixel views)
                             └──► ABDaemon / HubDaemon (agent JSON serialization)
```

- `ABReader` owns `ReaderDocument`, `ReaderBlock`, `ReaderBuilder`, `SemanticTree`, `TreeRow`, `TUISelectOption` (renamed `SelectOption`), `OmniboxResolver`, and `Codable` JSON DTOs.
- `ABTUI` re-exports or wraps `ABReader` for terminal cell wrapping (`ReaderRow`, `ReaderLayout+Wrapping.swift`) and inline image slots.
- Result: the exact `@eN` refs, landmark folding, protected-field redaction, and form metadata seen by an agent in JSON match what a human sees when attaching `browserctl tui` to the same session.

### 2.2 Persistent Profile Concurrency and Lifecycle

- Each persistent profile (`--profile <name>`, e.g. `shop`, `youtube`) maps to at most **one active Chromium session** at a time.
- Concurrent Orca bot callers targeting the same profile serialize through the existing daemon write queue (`Sources/ABDaemon/SessionCommandQueue.swift`, `Sources/ABDaemon/WriteTurns.swift`).
- Idle timeout (`Sources/ABDaemon/Janitor.swift`, currently 1800s default):
  - Closes the Chromium process to reclaim RAM.
  - Preserves the profile directory (cookies, IndexedDB, localStorage, service workers) and session journal (`state.json`, already supported by `JournalStore.clearSessionDirectory(..., keepingJournal: journal?.profile != nil)`).
  - The next agent call transparently resumes the session on that profile without losing login state.

### 2.3 Unified 3-Channel Human Handoff

When `GateDetector` (`Sources/ABChromium/GateDetector.swift`) or an explicit `request_human` call pauses automation, the daemon emits a single normalized `GateHandoff` object in both the RPC error (`human_required`) and the `events` stream:

```json
{
  "code": "human_required",
  "session": "shop",
  "profile": "shop",
  "gate": {
    "kind": "payment",
    "marker": "checkout:submit-payment",
    "tab": "t1",
    "url": "https://example-shop.com/checkout"
  },
  "channels": {
    "tui": "browserctl tui --session shop --takeover",
    "portal": "browserctl portal --session shop",
    "remote": {
      "available": true,
      "paired_devices": 1,
      "hint": "browserctl remote serve"
    }
  }
}
```

- **Gate kinds** (`Sources/ABCore/ControlLease.swift`): extend `GateKind` from `{ captcha, auth }` to `{ captcha, auth, otp, payment }`.
- **Autonomy rule**:
  - Search, product inspection, variant/option selection, coupon check, and cart mutations are allowed under agent control.
  - Submitting credentials, OTP/2FA verification, CAPTCHA solving, or finalizing payment triggers `human_required` and refuses agent writes until human handback (`wait_human_done`).
  - Passwords and OTP inputs entered by a human remain `Redacted` and are never written to snapshots, events, or logs.

---

## 3. v4 Unified Agent Contract (Breaking)

### 3.1 Breaking Removals and Consolidations

1. **Single ref namespace (`@eN`)**: Remove integer `element` indices (`page` + `click element: 3`). Every interactive target uses `@eN` (or explicit CSS/text selector when needed).
2. **Remove `action: "command"` split**: Promote Chromium RPC capabilities into first-class `browser` actions so agents use one consistent schema across MCP and `browserctl --json`.
3. **Promote CLI-only non-secret controls**: Session lifecycle, storage/cookie management (with value redaction rules intact), uploads, downloads, dialogs, permissions, emulation, and routes become unified actions.
4. **Drop raw TUI presentation from agent output**: No ANSI escapes, terminal column wrapping, or cell grids in MCP/JSON responses.

### 3.2 Action Surface

| Category | Actions | Notes |
| --- | --- | --- |
| Session & profile | `session_open`, `session_list`, `session_close`, `session_resume`, `session_relaunch` | Persistent `profile` first-class; auto-resumes closed persistent profiles |
| Navigation & tabs | `open`, `navigate`, `back`, `forward`, `reload`, `tabs`, `select_tab`, `close_tab` | Automatic tracking of OAuth/checkout popups in tab list |
| Structured read | `read` (`view: "reader" \| "semantic" \| "both"`, `focus: bool`, `delta: bool`, `scope: "@eN" \| "main"`) | Replaces both `page` and `snapshot`; returns Reader/Semantic JSON |
| Direct interaction | `click`, `fill`, `type`, `press`, `select`, `hover`, `drag`, `scroll`, `upload` | All accept `@eN` ref (or selector); `press` supports full key set including F1–F12 |
| Synchronization & dialogs | `wait`, `dialog` (`status \| accept \| dismiss`) | Supports element visible/hidden, URL/network idle, download, `human_done` |
| Rich media (high-level) | `media` (`status \| play \| pause \| seek \| rate \| volume \| mute`), `transcript`, `frames` | Works on `<video>`/`<audio>` + caption tracks/chapters; `frames` captures timestamped images for multimodal inspection |
| Feeds & listings (high-level) | `feed` (`expand \| load_more \| comments \| sort`) | Handles infinite scroll, comment threads, YouTube community posts, shopping reviews/listings with deduplicated diff |
| Downloads | `download` (`start \| list \| wait`, `strategy: "auto" \| "browser" \| "stream"`) | Hybrid engine: Chromium download for direct files; cookie-authenticated `yt-dlp` + `ffmpeg` for DASH/HLS streams |
| Inspection & capture | `screenshot`, `pdf`, `js` (`world: "isolated" \| "main"`), `network`, `response_body`, `har`, `console`, `trace` | Full CDP observability; query/header secret masking retained |
| State & browser controls | `cookies`, `storage`, `permissions`, `clipboard`, `emulate`, `route`, `history`, `bookmarks` | Cookie/storage values masked by default in agent responses unless explicitly authorized by policy |
| Human handoff | `control`, `request_human`, `wait_human_done` | Exposes 3-channel handoff (`tui`, `portal`, `remote`) and lease epoch |

### 3.3 `read` Response Schema (Reader / Semantic JSON)

```json
{
  "schema_version": 4,
  "session": "youtube",
  "profile": "youtube",
  "tab": "t1",
  "url": "https://www.youtube.com/watch?v=...",
  "title": "Video Title",
  "generation": 14,
  "lease": {
    "state": "agentControl",
    "held_by": null,
    "gate": null
  },
  "dialog": null,
  "scroll": {
    "x": 0,
    "y": 420,
    "viewport_height": 900,
    "document_height": 4800,
    "at_bottom": false
  },
  "reader": {
    "focus_mode": true,
    "folded_chrome_blocks": 12,
    "blocks": [
      {
        "id": "b1",
        "kind": "heading",
        "level": 1,
        "landmark": "main",
        "text": "Video Title",
        "refs": []
      },
      {
        "id": "b2",
        "kind": "control",
        "landmark": "main",
        "text": "[Subscribe]",
        "refs": ["@e18"],
        "traits": []
      },
      {
        "id": "b3",
        "kind": "image",
        "landmark": "main",
        "text": "Thumbnail alt text",
        "refs": ["@e19"],
        "image_index": 2
      }
    ]
  },
  "semantic": {
    "rows": [
      {
        "ref": "@e18",
        "depth": 2,
        "role": "button",
        "name": "Subscribe",
        "states": [],
        "activation": "click"
      },
      {
        "ref": "@e24",
        "depth": 3,
        "role": "combobox",
        "name": "Size",
        "states": [],
        "activation": "select",
        "options": [
          { "label": "M", "selected": true },
          { "label": "L", "selected": false }
        ]
      }
    ],
    "omitted_count": 0
  },
  "media": [
    {
      "ref": "@e5",
      "kind": "video",
      "paused": false,
      "current_time": 42.5,
      "duration": 612.0,
      "playback_rate": 1.0,
      "muted": false,
      "caption_tracks": [
        { "lang": "ko", "label": "Korean", "kind": "subtitles", "auto_generated": false },
        { "lang": "en", "label": "English (auto-generated)", "kind": "captions", "auto_generated": true }
      ]
    }
  ]
}
```

Design notes:
- **Token efficiency**: Default `read` returns `view: "reader"` with `focus: true` (folding header/nav chrome via `ReaderDocument`'s existing landmark folding) plus interactive refs and media summary. Agents request `view: "semantic"` or `view: "both"` when full AX hierarchy is needed, and `delta: true` to receive only blocks/rows changed since `generation`.
- **Protected fields**: Password/secret fields keep `states: ["password"]` (and `"filled"` when non-empty) and NEVER serialize `value`, preserving the invariant in `Sources/ABTUI/SemanticTree.swift:117-119`.

---

## 4. High-Level Action Specifications for Orca Bot Scenarios

### 4.1 Video Viewing (`media`, `transcript`, `frames`)

Instead of streaming a GUI video window to an agent:
- **`media`**: Inspects and controls `<video>` / `<audio>` elements via CDP/DOM (`play`, `pause`, `seek`, `rate`, `mute`, volume, buffered ranges, active track).
- **`transcript`**: Extracts structured timed captions and chapters:
  1. Reads HTML5 `<track>` / `TextTrack` cues when present.
  2. Reads platform player caption/chapter metadata via isolated/main-world extractor or intercepted timed-text responses (e.g., YouTube `timedtext` / player response tracks) when `<track>` is not populated.
  3. Returns `{ language, chapters: [{ title, start, end }], cues: [{ start, end, text }] }`.
- **`frames`**: Seeks (or samples) the active video at requested timestamps (or interval) and captures JPEG/PNG keyframes saved as artifacts with timestamps, allowing multimodal agents to "watch" visual content on demand.

### 4.2 Hybrid Media & File Download (`download`)

- **`strategy: "browser"`**: Uses existing Chromium CDP download tracking (`Sources/ABChromium/BrowserDownloads.swift`, `download.list`, `download.wait`), returning saved local path, MIME type, size, and SHA-256.
- **`strategy: "stream"`** (or `"auto"` when the URL/page is an adaptive streaming source such as YouTube DASH/HLS):
  1. Exports only the target origin's cookies from the active `ABDaemon` session to an owner-only (`0600`) temporary Netscape cookie file inside the session temp directory (never logged, never returned to the agent, deleted in `defer` immediately after subprocess exit).
  2. Invokes locally installed `yt-dlp` (with `ffmpeg` for muxing/audio extraction) using safe argument arrays (no shell interpolation), supporting `format` (`video`, `audio`, `best`, `max_height`), `subtitles`, and `output_dir` constrained to allowed download directories.
  3. If `yt-dlp` or `ffmpeg` is missing, returns a structured actionable error (`dependency_missing`) naming the missing binary rather than failing ambiguously.
  4. Respects DRM boundaries: DRM-encrypted streams fail cleanly with `drm_protected` (no bypass attempts).

### 4.3 Feeds, Community Posts, Comments, and Shopping Listings (`feed`)

- **`feed`**: Abstracts repetitive infinite-scroll and "Show more / Load comments" loops across YouTube community posts, YouTube comments, and e-commerce product/review lists:
  - Scrolls container or document incrementally, clicks expansion controls when requested (`expand: true`), waits for DOM settle, and returns deduplicated structured items (`blocks` + `@eN` refs) with `has_more` and `cursor`.
  - Bounded by explicit `max_items` and `max_scrolls` budgets so an agent cannot hang on infinite feeds.

### 4.4 Shopping and Checkout Safety (`GateDetector`)

- Extends `GateDetector` (`Sources/ABChromium/GateDetector.swift`) with checkout/payment and OTP detection signals:
  - Payment markers: card number/CVV/expiry inputs (`autocomplete="cc-number"`, `"cc-csc"`), payment iframe origins (Stripe, Toss Payments, KG Inicis, Naver Pay, Payco, Samsung Pay, Apple Pay, PayPal, etc.), final "Place order / 결제하기 / 주문 완료" submission boundaries.
  - OTP markers: `autocomplete="one-time-code"`, SMS/passkey/2FA verification walls.
- Cart preparation stays autonomous; crossing a payment/OTP/auth/CAPTCHA boundary pauses the session and returns the 3-channel `GateHandoff` payload.

---

## 5. Current Codebase Gap Matrix

All existing statuses below are verified against HEAD `3810f9d9` (`v3.2.1`).

| Capability | Current Status | Codebase Evidence | Work Needed for v4 |
| --- | --- | --- | --- |
| Chromium session, tabs, navigation, popups | **Implemented** | `Sources/ABChromium/BrowserTabs*.swift`, `Sources/ABDaemon/Router+Page.swift` | Wire directly into unified v4 MCP actions |
| Persistent profiles & resume journal | **Implemented** | `Sources/ABDaemon/Janitor.swift`, `JournalStore.swift`, `SessionManager+BrowserStart.swift` | Auto-resume closed persistent profile on first v4 action; enforce 1-session-per-profile serialization |
| Reader & Semantic model (`@eN`, focus fold, password masking) | **Implemented (TUI-only)** | `Sources/ABTUI/ReaderDocument.swift`, `ReaderBuilder.swift`, `SemanticTree.swift` | Extract to UI-free `ABReader` target; add `Codable` JSON DTOs + `delta` diffing; expose via `read` |
| Unified `@eN` ref contract (no `element` split) | **Partial (split)** | `Sources/BrowserKit/Catalog/BrowserFields.swift:163`, `Sources/ABProtocol/Methods.swift` | Remove integer `element` path and `action: "command"` wrapper in v4 MCP |
| Click, fill, type, press, select, hover, drag, scroll, upload | **Implemented (RPC)** | `Sources/ABProtocol/Methods.swift:16-77`, `Sources/ABChromium/ActionExecutor*.swift` | Expose all uniformly in v4 `browser` tool (currently split between basic actions and `command`) |
| Dialogs (alert/confirm/prompt) | **Implemented (RPC)** | `Sources/ABChromium/BrowserPage+Dialogs.swift`, `Sources/ABDaemon/Router+Dialogs.swift` | Expose as first-class `dialog` action + include in `read` envelope |
| Cookies & Web Storage | **Implemented (CLI-only for writes/storage)** | `Sources/ABChromium/BrowserPage+Storage.swift`, `Sources/ABDaemon/Router+Storage.swift`, `HostedDaemon+BrowserCommand.swift:40` | Expose metadata/safe ops in v4 MCP while keeping secret values masked by policy |
| Network, HAR, route mocking, console, trace, PDF, emulation | **Implemented (RPC)** | `Sources/ABProtocol/Methods.swift:44-78`, `Sources/ABChromium/BrowserPage+InterceptionAndEmulation.swift`, `BrowserTracing.swift` | Expose uniformly as v4 actions (no `command` indirection) |
| Browser permissions (geo, notifications, clipboard, mic/cam) | **Missing** | No `Browser.grantPermissions` / `Emulation.setGeolocationOverride` RPC in `Sources/ABProtocol/Methods.swift` | Add CDP permission & geolocation RPCs and `permissions` action |
| Clipboard read/write | **Missing** | Not in `Sources/ABProtocol/Methods.swift` | Add scoped clipboard action (with opt-in policy) |
| History & bookmarks inspection | **Partial (back/forward only)** | `pageBack`, `pageForward` only; no profile history/bookmarks query | Add `history` (tab + profile SQLite read-only) and `bookmarks` read/manage actions |
| Media control (`<video>`/`<audio>`), `transcript`, `frames` | **Missing** | No media/transcript/keyframe RPCs in `Sources/ABProtocol/Methods.swift` | Add `ABChromium/BrowserPage+Media.swift` + `media`, `transcript`, `frames` actions |
| Hybrid streaming download (`yt-dlp` + `ffmpeg`) | **Missing** | `Sources/ABChromium/BrowserDownloads.swift` handles Chromium downloads only | Add `ABMediaDownload` helper with ephemeral `0600` cookie handoff and output-path sandboxing |
| Feed / infinite scroll / comments / posts (`feed`) | **Missing** | Only primitive `pageScroll` and `pageSnapshot` exist | Add bounded `feed` collector with DOM-settle wait and block deduplication |
| Payment & OTP gate detection + 3-channel handoff payload | **Partial (`captcha`/`auth` only)** | `Sources/ABCore/ControlLease.swift:2-7`, `Sources/ABChromium/GateDetector.swift` | Add `GateKind.payment`, `GateKind.otp`, checkout/OTP heuristics, and unified `channels` handoff object |
| Human TUI / Portal / Remote attachment | **Implemented** | `Sources/AutomatedChromeCLI/TUICommand.swift`, `Sources/ABPortal/`, `Sources/HubRemote/` | Ensure TUI attaches seamlessly to persistent profiles opened by Orca bots and surfaces `payment`/`otp` banners |
| Pre-existing repo lint gate (`TerminalDriverTests`) | **Broken (unrelated files)** | `Sources/HubApproval/ApprovalPanel.swift`, `Tests/MacControlTests/ApprovalPanelTests.swift` fail `SwiftLintTests` | Fix lint violations in a hygiene prerequisite so TUI/driver test suite is green |

---

## 6. Staged Implementation Plan

| Stage | Goal | Key Deliverables | Verification |
| --- | --- | --- | --- |
| **Stage 0** | Green baseline | Fix existing SwiftLint violations in `ApprovalPanel.swift` / `ApprovalPanelTests.swift` so `TerminalDriverTests` passes 100% | `TerminalUITests`, `TerminalDriverTests`, `ABTUITests` all green |
| **Stage 1** | Pure `ABReader` & `read` JSON | Extract UI-free `ABReader` target from `ABTUI`; add `Codable` Reader/Semantic JSON schema + `delta` mode + scroll/media summary; keep `ABTUI` visually identical | Unit tests for `ABReader` JSON serialization, password redaction, and `ABTUITests` regression |
| **Stage 2** | v4 Unified `browser` Contract | Cut over `browser` MCP + `browserctl --json` to single `@eN` ref and unified actions (eliminating `element` vs `@eN` and `command` split); auto-resume persistent profiles; update `skills/gesturehub/` docs & contract tests | Contract snapshot tests, `HubCLITests`, `BrowserKitTests`, `HubDaemonTests` |
| **Stage 3** | Desktop Parity Primitives | Add `permissions` (geolocation/notifications/camera/mic), `clipboard`, `history`, `bookmarks`, and full key parity (F1–F12) to `ABProtocol` + `ABChromium` | Unit + Chromium integration tests in `ABProtocolTests` and `ABChromiumTests` |
| **Stage 4** | Rich Media & Feed Actions | Implement `media`, `transcript` (captions + chapters), `frames` (timestamped keyframe capture), `feed` (bounded infinite scroll/comments/posts), and hybrid `download` (`BrowserDownloads` + cookie-authenticated `yt-dlp`/`ffmpeg`) | Fixture-server E2E tests (HTML5 video + tracks + infinite feed + mock stream) and real YouTube smoke test |
| **Stage 5** | Shopping Safety & 3-Channel Handoff | Add `GateKind.payment` and `GateKind.otp` detection; emit unified `GateHandoff` (`tui`, `portal`, `remote`); update `ABTUI` banners and Orca bot handoff guidance | `GateDetector` unit tests, checkout fixture E2E test, live TUI + Portal + Remote takeover/handback verification |
| **Stage 6** | Rollout & Skill Sync | Update GestureHub plugin/skill catalog (`skills/gesturehub/references/browser.md`, `catalog/`), Orca bot guidance, and release `GestureHub.app` | Full test suite + live Orca bot scenario verification (shopping cart-to-gate, YouTube transcript/frames/download, community posts) |

---

## 7. Open Engineering Risks to Review

1. **Breaking cutover for running Orca bots**: Switching `browser` MCP directly to v4 (`@eN` only, no `element`, no `command`) requires updating Orca bot prompts/skills (`skills/gesturehub/`) in lockstep with Stage 2/6.
2. **Payment gate precision**: Over-broad checkout heuristics could block cart/shipping-address steps prematurely, while narrow heuristics could miss localized Korean/global PG modals. Recommend starting with deterministic markers (card/CVV/OTP inputs, known PG iframe hosts, final submit buttons) plus an explicit site-rule test corpus.
3. **Ephemeral cookie handoff for `yt-dlp`**: Must guarantee `0600` permissions, per-invocation temp file removal even on cancellation/SIGTERM, and zero cookie leakage into stderr/logs/telemetry.
4. **External binary lifecycle (`yt-dlp`, `ffmpeg`)**: `yt-dlp` breaks periodically with YouTube frontend changes; `download` should surface clear `yt-dlp` update hints when extractor errors occur rather than treating them as browser crashes.

# browser command: back, forward, reload, tab list, tab new, tab switch, tab close, dialog status, dialog accept, dialog dismiss, cookie list, cookie delete, cookie clear, storage delete, storage clear, download list, upload, pdf, network list, network clear, network har, console, console clear, console capture, route add, route list, route remove, route clear, emulate viewport, emulate ua, emulate reset, events, request-human, trace start, trace stop, record start, record stop, record status

Generated from the catalog by `scripts/generate-reference.sh`. Do not edit.

## browser command: Run an automation command under the session's site policy. Unavailable on webkit, devtools, extension, apple_events. Use a separate chromium session. It cannot act on a signed-in browser tab.
Needs engine: chromium; state: pinned Chromium executable; state: agent control, re-read page after handback
Changes: Except for wait for human-done, a missing session opens with its own persistent profile. Use page numbers with browser click and fill, and snapshot refs with command. CLI-only commands: connect, cookie set, daemon status, daemon stop, handback, install, replay, schema, session close, session list, session open, session relaunch, session resume, storage get, storage list, storage set, takeover, tui.
The result proves: The opening client sets session limits, even on first use. Conflicting limits refuse reuse. Start the MCP server with BROWSERHUB_ALLOW_DOMAINS and BROWSERHUB_DENY_DOMAINS (comma or space lists) or BROWSERHUB_NO_EVAL=1. In a shell, browserctl session open accepts --allow-domain and --deny-domain (repeatable) and --no-eval. Deny wins. No-eval blocks js, eval and wait fn. Domain rules check the main page before and after reads. They do not block frames or requests of an allowed page. While a tab has a route rule, frames from denied hosts can fail to load. A denied site can receive a request before a click or script is rejected. Only pages the call moved or opened can be blanked. In a connected browser this includes popups traced to the source tab. Existing denied pages and unrelated tabs stay intact. Denied pages refuse reads, reload and input, even from a person, except button release. You can still list tabs or open an allowed URL, even with a dialog. From a denied page use back or forward to an allowed destination. Tab list and close work. Tab new and switch require an allowed destination. Leaving can dismiss dialogs and accept beforeunload, losing edits. Dialog dismiss hides the message and prompt default. Dialog status and accept are refused. Emulate, route, console capture on or off, console clear, network clear and cookie clear still work. Cookie set (CLI only) and delete require a URL or domain there. Console rows, requests and events from denied pages are omitted or have no text.
Not checked: No takeover, human input, daemon or session administration or watch streams. Cookie list hides cookie values. Eval can expose cookies and storage. Treat network results as secret, including response bodies.
  command: one of open, snapshot, click, fill, type, press, hover, select, drag, scroll, wait, eval, screenshot, get, back, forward, reload, tab list, tab new, tab switch, tab close, dialog status, dialog accept, dialog dismiss, cookie list, cookie delete, cookie clear, storage delete, storage clear, download list, upload, pdf, network list, network clear, network har, console, console clear, console capture, route add, route list, route remove, route clear, emulate viewport, emulate ua, emulate reset, events, request-human, trace start, trace stop, record start, record stop, record status; required
  engine: one of chromium; Only the pinned Chromium backend.; required; old spelling automated_chrome for chromium
  session: text, at most 64 bytes; ASCII letters, digits, dot, underscore or hyphen. No leading dot.; default default
  With command back: Go back in this tab. Check navigated and URL before assuming a history change.
    options: object; Use only the fields of this command.
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
      timeout_ms: whole number 1 to 600000; milliseconds; Time budget for this operation. A timeout after input can leave partial effects.; default 30000
  With command forward: Go forward in history. Check navigated and URL for an actual change.
    options: object; Use only the fields of this command.
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
      timeout_ms: whole number 1 to 600000; milliseconds; Time budget for this operation. A timeout after input can leave partial effects.; default 30000
  With command reload: Reload the tab. Returns navigation state. Unsent form data may be lost.
    options: object; Use only the fields of this command.
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
      timeout_ms: whole number 1 to 600000; milliseconds; Time budget for this operation. A timeout after input can leave partial effects.; default 30000
  With command tab list: List automation tabs. Returns tN IDs, URLs, titles and the active selection.
  With command tab new: Create a tab, optionally loading a URL. The new tab becomes active. Check its URL.
    options: object; Use only the fields of this command.
      url: text; HTTP, HTTPS or about:blank. Subject to the session's site policy.
      timeout_ms: whole number 1 to 600000; milliseconds; Time budget for this operation. A timeout after input can leave partial effects.; default 30000
  With command tab switch: Select a tab from tab list. Switching to a denied tab is refused. Read a new snapshot before using refs.
    options: object; Use only the fields of this command.; required
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.; required
  With command tab close: Close a tab. The last tab cannot close. Unsent input can be lost.
    options: object; Use only the fields of this command.
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
  With command dialog status: Read a pending alert, confirm, prompt or beforeunload dialog. Reports kind and message or no pending dialog. Refused on denied pages.
    options: object; Use only the fields of this command.
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
  With command dialog accept: Accept a pending dialog, optionally answering a prompt. Resumes scripts. Accepting beforeunload can lose unsent input. Refused on denied pages.
    options: object; Use only the fields of this command.
      text: text, may be empty; Prompt only. Omit for the prefilled answer. Empty submits blank.
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
      timeout_ms: whole number 1 to 600000; milliseconds; Time budget for this operation. A timeout after input can leave partial effects.; default 10000
  With command dialog dismiss: Cancel a pending dialog. A denied page hides the message and prompt default. Check for subsequent dialogs.
    options: object; Use only the fields of this command.
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
  With command cookie list: List cookies across all sites and tabs. Domain includes subdomains. Tab does not filter. Values are hidden. A shell reads them with browserctl cookie list --show-values.
    options: object; Use only the fields of this command.
      domain: text; Cookie domain.
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
  With command cookie delete: Delete a named cookie. Check the remaining URL, domain and path variants.
    options: object; Use only the fields of this command.; required
      name: text; Cookie name without separators or control characters.; required
      url: text; Cookie URL, otherwise the selected page supplies context.
      domain: text; Cookie domain.
      path: text; Cookie path in the site.
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
  With command cookie clear: Clear browser cookies. Can sign you out across the session.
    options: object; Use only the fields of this command.
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
  With command storage delete: Remove one Web Storage key. Other origins are unaffected.
    options: object; Use only the fields of this command.; required
      key: text; Web Storage key.; required
      session_storage: true or false; Use sessionStorage for this tab instead of localStorage for this origin.; default false
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
  With command storage clear: Clear this origin's selected Web Storage area. Deletes all keys in that area. Cookies remain separate.
    options: object; Use only the fields of this command.
      session_storage: true or false; Use sessionStorage for this tab instead of localStorage for this origin.; default false
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
  With command download list: List known downloads and their states. Use wait with download for completion. Unavailable with connect.
    options: object; Use only the fields of this command.
      tab: text; tN from tab list. Omit for all tabs.
  With command upload: Set files on a file input without the native chooser. The input receives readable regular files. This does not confirm a server accepted them.
    options: object; Use only the fields of this command.; required
      target: text; @eN from a snapshot, css=selector, text=substring or role=button[name="Save"]. First match wins in document order. Check with get count. Quoted text is exact and case-sensitive, unquoted ignores case. CSS sees only the main document. For frames and shadow roots use @eN, text= or role= with name, exact or level. Use @fN for scope only. Refs start at 1 with at most nine digits and no leading zero.; required
      files: list of text, at least 1 items; One or more readable regular files. The site can read their contents. The client supplies absolute paths. No .. component.; required
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
      gen: whole number at least 1; Snapshot generation for @eN only. Changes on main document load. Mismatch refuses input with stale_ref. Ignored for selectors or without a target.
      timeout_ms: whole number 1 to 600000; milliseconds; Time budget for this operation. A timeout after input can leave partial effects.; default 10000
  With command pdf: Print a page as PDF. Always writes a file, numbered in session artifacts by default. Inline additionally includes base64 in JSON. Printing uses print styles.
    options: object; Use only the fields of this command.
      output: text; File path. Replaces an existing file. The client supplies absolute paths. No .. component.
      landscape: true or false; Use landscape orientation.; default false
      background: true or false; Print background graphics.; default false
      inline: true or false; Include base64 in the result.; default false
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
  With command network list: List retained HTTP requests, optionally filtering by status and URL. Drops indicate loss. Token-like query values and five sensitive headers are masked. Other headers and URLs can expose tokens. Requests inside cross-site iframes can be missing. With domain rules, requests from denied frames are omitted without increasing the drop count.
    options: object; Use only the fields of this command.
      status: whole number 100 to 599; Exact HTTP status to keep.
      url: text; Substring of the URL.
      limit: whole number 1 to 500; rows; Newest matches. Omit for all retained.
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
  With command network clear: Discard retained network records. Returns the count removed.
    options: object; Use only the fields of this command.
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
  With command network har: Export the tab's recorded requests as HAR 1.2. Returns path, entry and drop counts. Files may hold secrets. Requests inside cross-site iframes can be missing. With domain rules, requests from denied frames are omitted without increasing the drop count.
    options: object; Use only the fields of this command.
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
      path: text; Output file. Replaces an existing file. Defaults to a session artifact. The client supplies absolute paths. No .. component.
  With command console: Read retained Chromium console messages. Page messages and exceptions need console capture on per tab, then reload. Until then only browser logs such as failed loads are kept. An empty list does not rule out errors. Drops indicate loss.
    options: object; Use only the fields of this command.
      level: one of debug, log, info, warning, error; Keep only this console severity.
      limit: whole number 1 to 500; rows; Newest matches. Omit for all retained.
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
  With command console clear: Discard recorded console messages. Returns the count removed.
    options: object; Use only the fields of this command.
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
  With command console capture: Enable or disable console capture in this tab. Enabling Runtime can be detected by page scripts. No earlier logs are recovered.
    options: object; Use only the fields of this command.; required
      state: one of on, off; Off by default per tab.; required
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
  With command route add: Intercept matching requests in this tab. First matching rule wins. Mock options need mock. Continue passes through. Requests inside cross-site iframes can bypass rules. With domain rules, a document from a denied host fails before any route rule is asked.
    options: object; Use only the fields of this command.; required
      pattern: text, at most 2048 bytes; Match the entire request URL. * matches any substring. No newlines.; required
      action: one of block, mock, continue; Block, mock a response or continue the request.; required
      status: whole number 100 to 599; Mock HTTP status. Default 200.; needs action = mock
      body: text, may be empty; Mock response body. Defaults to empty.; needs action = mock
      content_type: text; One-line mock MIME type. Default text/plain; charset=utf-8. Use application/json for JSON.; needs action = mock
      header: list of text; Extra mock response header, Name:Value. Repeat to add more.; needs action = mock
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
  With command route list: List interception rules in order. Returns rule IDs and hits.
    options: object; Use only the fields of this command.
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
  With command route remove: Remove one interception rule by ID. Other rules remain.
    options: object; Use only the fields of this command.; required
      id: text; ID from route list.; required
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
  With command route clear: Remove all interception rules in this tab. Returns the number removed.
    options: object; Use only the fields of this command.
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
  With command emulate viewport: Resize the Chromium viewport and optionally emulate mobile. Updates CSS dimensions and scale. It does not change the physical display.
    options: object; Use only the fields of this command.; required
      width: whole number 1 to 10000; CSS pixels; Viewport width.; required
      height: whole number 1 to 10000; CSS pixels; Viewport height.; required
      scale: number 0 to 10, not 0; device pixels per CSS pixel; Device scale factor, above zero.; default 1
      mobile: true or false; Enable mobile viewport emulation.; default false
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
  With command emulate ua: Override the User-Agent for this tab. Cross-site iframes can keep the default. Automation can still be detected.
    options: object; Use only the fields of this command.; required
      user_agent: text, at most 1024 bytes; Replacement User-Agent without newlines.; required
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
  With command emulate reset: Clear viewport and User-Agent overrides. Returns the count cleared.
    options: object; Use only the fields of this command.
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
  With command events: Read retained session events oldest first. Resume with since. URL fields mask token-like query values as in network list. Messages can still contain secrets.
    options: object; Use only the fields of this command.
      since: whole number at least 0; Exclusive sequence. Omit for all retained.
      limit: whole number 1 to 500; rows; Oldest matches. Omit for all retained.
      kinds: text; Comma-separated event kinds: sessionOpened, sessionClosed, sessionRelaunched, tabOpened, tabSwitched, tabClosed, navigated, dialogOpened, dialogClosed, actionCompleted, consoleAdded, networkRecorded, control.requested, control.taken, control.released, control.humanInput
  With command request-human: Ask a person to handle a gate. Posts a request and moves no control: a person has to take over. Only a detected gate or takeover blocks agent actions. Stop acting and use wait with for human-done.
    options: object; Use only the fields of this command.
      reason: text; Explain why a person is needed.
  With command trace start: Start a Chromium performance trace. Trace data can contain page content. Domain rules forbid traces with pictures, including patterns matching disabled-by-default-devtools.screenshot. Use the default categories.
    options: object; Use only the fields of this command.
      categories: list of text; Trace category. Repeatable. Defaults to timeline categories.
  With command trace stop: Stop tracing and write a JSON artifact. Returns a path, event count and bytes.
    options: object; Use only the fields of this command.; required
      path: text; Absolute output path. Replaces an existing file. No .. component.; required
  With command record start: Start recording replayable automation actions. Records navigation, tabs and element actions sent with command. Also records numbered open, navigate, back, forward, reload, select_tab and close_tab. Numbered browser click, fill and key are skipped. Use command click, fill and press. Typed text is clear except in password fields. Keys sent with press are always clear. Uploads, eval, waits, dialogs, cookies, storage, routes and emulation are silently skipped.
  With command record stop: Finish recording to a JSON file. Returns the path and step and redaction counts.
    options: object; Use only the fields of this command.; required
      path: text; Absolute output path. Replaces an existing file. No .. component.; required
  With command record status: Inspect the current recording. Reports whether recording and the number of steps.
Error policy_blocked: Site or script limits, .. in a path or password value or HTML. Choose an allowed site or read, or omit parent path components.
Error human_required: A person has control or a gate is pending. Wait for handback, then read again.
Example: browser {"action":"command","command":"open","engine":"chromium","options":{"url":"about:blank"}}
Example: browser {"action":"command","command":"snapshot","engine":"chromium"}
Example: browser {"action":"command","command":"click","engine":"chromium","options":{"target":"@e1"}}
Command: none, MCP only

# browser command: open, snapshot, click, fill, type, press, hover, select, drag, scroll, wait, eval, screenshot, get

Generated from the catalog by `scripts/generate-reference.sh`. Do not edit.

## browser command: Run an automation command under the session's site policy. Unavailable on webkit, devtools, extension, apple_events. Use a separate chromium session. It cannot act on a signed-in browser tab.
Needs engine: chromium; state: pinned Chromium executable; state: agent control, re-read page after handback
Changes: Except for wait for human-done, a missing session opens with its own persistent profile. Use page numbers with browser click and fill, and snapshot refs with command. CLI-only commands: connect, cookie set, daemon status, daemon stop, handback, install, replay, schema, session close, session list, session open, session relaunch, session resume, storage get, storage list, storage set, takeover, tui.
The result proves: The opening client sets session limits, even on first use. Conflicting limits refuse reuse. Start the MCP server with BROWSERHUB_ALLOW_DOMAINS and BROWSERHUB_DENY_DOMAINS (comma or space lists) or BROWSERHUB_NO_EVAL=1. In a shell, browserctl session open accepts --allow-domain and --deny-domain (repeatable) and --no-eval. Deny wins. No-eval blocks js, eval and wait fn. Domain rules check the main page before and after reads. They do not block frames or requests of an allowed page. While a tab has a route rule, frames from denied hosts can fail to load. A denied site can receive a request before a click or script is rejected. Only pages the call moved or opened can be blanked. In a connected browser this includes popups traced to the source tab. Existing denied pages and unrelated tabs stay intact. Denied pages refuse reads, reload and input, even from a person, except button release. You can still list tabs or open an allowed URL, even with a dialog. From a denied page use back or forward to an allowed destination. Tab list and close work. Tab new and switch require an allowed destination. Leaving can dismiss dialogs and accept beforeunload, losing edits. Dialog dismiss hides the message and prompt default. Dialog status and accept are refused. Emulate, route, console capture on or off, console clear, network clear and cookie clear still work. Cookie set (CLI only) and delete require a URL or domain there. Console rows, requests and events from denied pages are omitted or have no text.
Not checked: No takeover, human input, daemon or session administration or watch streams. Cookie list hides cookie values. Eval can expose cookies and storage. Treat network results as secret, including response bodies.
  command: one of open, snapshot, click, fill, type, press, hover, select, drag, scroll, wait, eval, screenshot, get, back, forward, reload, tab list, tab new, tab switch, tab close, dialog status, dialog accept, dialog dismiss, cookie list, cookie delete, cookie clear, storage delete, storage clear, download list, upload, pdf, network list, network clear, network har, console, console clear, console capture, route add, route list, route remove, route clear, emulate viewport, emulate ua, emulate reset, events, request-human, trace start, trace stop, record start, record stop, record status; required
  engine: one of chromium; Only the pinned Chromium backend.; required; old spelling automated_chrome for chromium
  session: text, at most 64 bytes; ASCII letters, digits, dot, underscore or hyphen. No leading dot.; default default
  With command open: Navigate to a URL. New sessions get their own persistent profile. Idle sessions close after 1800 seconds by default, losing temporary storage. Human control pauses the timer.
    options: object; Use only the fields of this command.; required
      url: text; HTTP, HTTPS or about:blank. Subject to the session's site policy.; required
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
      timeout_ms: whole number 1 to 600000; milliseconds; Time budget for this operation. A timeout after input can leave partial effects.; default 30000
  With command snapshot: Read the accessibility tree and @eN element or @fN frame refs. Refs belong to the snapshot generation. Check omission hints. Use scope to inspect frames.
    options: object; Use only the fields of this command.
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
      mode: one of interactive, full, text; Interactive elements, full tree or text only.; default interactive
      scope: text; Only a subtree from an @eN or @fN ref. Cannot be combined with diff.
      depth: whole number at least 1; levels; Keep levels starting at 1. Omit for all levels.
      viewport: true or false; Keep visible nodes and their ancestors.; default false
      diff: true or false; Compare with the previous compatible snapshot. Unavailable in text mode or with scope.; default false; when true, not with scope; when true, not with mode = text
      max_tokens: whole number at least 1; estimated tokens; Approximate budget at four UTF-8 bytes per token. Check the omissions.
  With command click: Click a target, including right or double click. Dispatch does not prove form success. A new tab returned as opened tN stays inactive. Use tab switch. A policy error can follow sent input. Check before retrying.
    options: object; Use only the fields of this command.; required
      target: text; @eN from a snapshot, css=selector, text=substring or role=button[name="Save"]. First match wins in document order. Check with get count. Quoted text is exact and case-sensitive, unquoted ignores case. CSS sees only the main document. For frames and shadow roots use @eN, text= or role= with name, exact or level. Use @fN for scope only. Refs start at 1 with at most nine digits and no leading zero.; required
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
      button: one of left, middle, right; Which mouse button to dispatch.; default left
      double: true or false; Send a double click.; default false
      gen: whole number at least 1; Snapshot generation for @eN only. Changes on main document load. Mismatch refuses input with stale_ref. Ignored for selectors or without a target.
      snapshot: true or false; Include the updated snapshot in the response.; default false
      timeout_ms: whole number 1 to 600000; milliseconds; Time budget for this operation. A timeout after input can leave partial effects.; default 10000
  With command fill: Replace a field or choose an option in a select. Empty text clears. For dates, datetime-local, time, month, week, color or range use click, type and press. For checkbox or radio click then check snapshot.
    options: object; Use only the fields of this command.; required
      target: text; @eN from a snapshot, css=selector, text=substring or role=button[name="Save"]. First match wins in document order. Check with get count. Quoted text is exact and case-sensitive, unquoted ignores case. CSS sees only the main document. For frames and shadow roots use @eN, text= or role= with name, exact or level. Use @fN for scope only. Refs start at 1 with at most nine digits and no leading zero.; required
      value: text, may be empty; Replacement text. Empty clears. On select, one value, label or option text.
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
      gen: whole number at least 1; Snapshot generation for @eN only. Changes on main document load. Mismatch refuses input with stale_ref. Ignored for selectors or without a target.
      snapshot: true or false; Include the updated snapshot in the response.; default false
      timeout_ms: whole number 1 to 600000; milliseconds; Time budget for this operation. A timeout after input can leave partial effects.; default 10000
      option: text, may be empty; One select value, label or text instead of field contents.
      Exactly one of: value, or option
  With command type: Type into the target without clearing first. Check the resulting value before retrying, or text can be duplicated.
    options: object; Use only the fields of this command.; required
      target: text; @eN from a snapshot, css=selector, text=substring or role=button[name="Save"]. First match wins in document order. Check with get count. Quoted text is exact and case-sensitive, unquoted ignores case. CSS sees only the main document. For frames and shadow roots use @eN, text= or role= with name, exact or level. Use @fN for scope only. Refs start at 1 with at most nine digits and no leading zero.; required
      text: text, may be empty; Typed key by key. Newline presses Enter and can submit. Use fill for multiline text.; required
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
      gen: whole number at least 1; Snapshot generation for @eN only. Changes on main document load. Mismatch refuses input with stale_ref. Ignored for selectors or without a target.
      snapshot: true or false; Include the updated snapshot in the response.; default false
      timeout_ms: whole number 1 to 600000; milliseconds; Time budget for this operation. A timeout after input can leave partial effects.; default 10000
  With command press: Press a key combination, optionally on a target. Dispatch does not confirm focus or submission.
    options: object; Use only the fields of this command.; required
      key: text; Enter Tab Escape Esc Backspace Delete Space ArrowUp ArrowDown ArrowLeft ArrowRight Home End PageUp PageDown or one printable character. Join Ctrl, Alt, Shift or Meta with + as in Shift+Tab. No Return or function keys.; required
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
      target: text; @eN from a snapshot, css=selector, text=substring or role=button[name="Save"]. First match wins in document order. Check with get count. Quoted text is exact and case-sensitive, unquoted ignores case. CSS sees only the main document. For frames and shadow roots use @eN, text= or role= with name, exact or level. Use @fN for scope only. Refs start at 1 with at most nine digits and no leading zero.
      gen: whole number at least 1; Snapshot generation for @eN only. Changes on main document load. Mismatch refuses input with stale_ref. Ignored for selectors or without a target.
      snapshot: true or false; Include the updated snapshot in the response.; default false
      timeout_ms: whole number 1 to 600000; milliseconds; Time budget for this operation. A timeout after input can leave partial effects.; default 10000
  With command hover: Move the mouse over a target without clicking. Read the page to check for a tooltip or menu.
    options: object; Use only the fields of this command.; required
      target: text; @eN from a snapshot, css=selector, text=substring or role=button[name="Save"]. First match wins in document order. Check with get count. Quoted text is exact and case-sensitive, unquoted ignores case. CSS sees only the main document. For frames and shadow roots use @eN, text= or role= with name, exact or level. Use @fN for scope only. Refs start at 1 with at most nine digits and no leading zero.; required
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
      gen: whole number at least 1; Snapshot generation for @eN only. Changes on main document load. Mismatch refuses input with stale_ref. Ignored for selectors or without a target.
      snapshot: true or false; Include the updated snapshot in the response.; default false
      timeout_ms: whole number 1 to 600000; milliseconds; Time budget for this operation. A timeout after input can leave partial effects.; default 10000
  With command select: Choose one or more HTML select options by value, label or text. Replaces the selection. Name every option to keep. Multiple values need a multiple select.
    options: object; Use only the fields of this command.; required
      target: text; @eN from a snapshot, css=selector, text=substring or role=button[name="Save"]. First match wins in document order. Check with get count. Quoted text is exact and case-sensitive, unquoted ignores case. CSS sees only the main document. For frames and shadow roots use @eN, text= or role= with name, exact or level. Use @fN for scope only. Refs start at 1 with at most nine digits and no leading zero.; required
      values: list of text, may be empty, at least 1 items; One or more option values, labels or texts. Supply multiple words for a multiple select.; required
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
      gen: whole number at least 1; Snapshot generation for @eN only. Changes on main document load. Mismatch refuses input with stale_ref. Ignored for selectors or without a target.
      snapshot: true or false; Include the updated snapshot in the response.; default false
      timeout_ms: whole number 1 to 600000; milliseconds; Time budget for this operation. A timeout after input can leave partial effects.; default 10000
  With command drag: Drag from one page target to another. Pointer dispatch does not confirm the drop was accepted.
    options: object; Use only the fields of this command.; required
      source: text; Drag start. @eN from a snapshot, css=selector, text=substring or role=button[name="Save"]. First match wins in document order. Check with get count. Quoted text is exact and case-sensitive, unquoted ignores case. CSS sees only the main document. For frames and shadow roots use @eN, text= or role= with name, exact or level. Use @fN for scope only. Refs start at 1 with at most nine digits and no leading zero.; required
      destination: text; Drop target. @eN from a snapshot, css=selector, text=substring or role=button[name="Save"]. First match wins in document order. Check with get count. Quoted text is exact and case-sensitive, unquoted ignores case. CSS sees only the main document. For frames and shadow roots use @eN, text= or role= with name, exact or level. Use @fN for scope only. Refs start at 1 with at most nine digits and no leading zero.; required
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
      gen: whole number at least 1; Snapshot generation for @eN only. Changes on main document load. Mismatch refuses input with stale_ref. Ignored for selectors or without a target.
      snapshot: true or false; Include the updated snapshot in the response.; default false
      timeout_ms: whole number 1 to 600000; milliseconds; Time budget for this operation. A timeout after input can leave partial effects.; default 10000
  With command scroll: Turn the wheel at a target, a point or the viewport center. Check the resulting position. Omit both deltas for 400 CSS pixels down.
    options: object; Use only the fields of this command.
      target: text; @eN from a snapshot, css=selector, text=substring or role=button[name="Save"]. First match wins in document order. Check with get count. Quoted text is exact and case-sensitive, unquoted ignores case. CSS sees only the main document. For frames and shadow roots use @eN, text= or role= with name, exact or level. Use @fN for scope only. Refs start at 1 with at most nine digits and no leading zero.; not with x; not with y
      dx: number; CSS pixels; Horizontal wheel amount. Defaults to zero.
      dy: number; CSS pixels; Positive is down. Defaults to zero if dx is given, otherwise 400.
      x: number; CSS pixels; Viewport x from the left. Supply x and y together, without a target.
      y: number; CSS pixels; Viewport y from the top. Supply x and y together, without a target.
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
      gen: whole number at least 1; Snapshot generation for @eN only. Changes on main document load. Mismatch refuses input with stale_ref. Ignored for selectors or without a target.
      snapshot: true or false; Include the updated snapshot in the response.; default false
      timeout_ms: whole number 1 to 600000; milliseconds; Time budget for this operation. A timeout after input can leave partial effects.; default 10000
      Together: x, y
  With command wait: Wait for page conditions, a completed download or handback. Page conditions combine. Hidden and detached match missing targets, including stale refs. Downloads and human-done are separate modes. Use state hidden to wait for an element to disappear. Use only a read-only fn. Commands that use the page queue until a page or download wait ends. Reads of events and of the recording do not. Start the action before the wait. Waiting for human-done requires an open session.
    options: object; Use only the fields of this command.; required
      target: text; @eN from a snapshot, css=selector, text=substring or role=button[name="Save"]. First match wins in document order. Check with get count. Quoted text is exact and case-sensitive, unquoted ignores case. CSS sees only the main document. For frames and shadow roots use @eN, text= or role= with name, exact or level. Use @fN for scope only. Refs start at 1 with at most nine digits and no leading zero.
      tab: text; tN from tab list. Defaults to active for page, all tabs for download.
      state: one of visible, attached, hidden, detached; Target state. Defaults to visible.; needs target
      text: text, may be empty; Case-sensitive substring of visible main document text, excluding frames.
      url: text; Substring of the URL.
      load: true or false; Wait for document load.; default false
      fn: text; JavaScript predicate. Blocked by no-eval.
      main_world: true or false; Run in the page's own world. The page can observe changes. With wait this needs fn.; default false; when true, needs fn
      download: true or false; Oldest pending delivery across tabs unless filtered. An older download in progress holds back newer files. Cancellation gives an error and advances the queue. Check the name. Unavailable with connect.; default false; when true, not with target; when true, not with state; when true, not with text; when true, not with url; when true, not with load = true; when true, not with fn; when true, not with main_world = true; when true, not with for
      save_as: text; File to replace, never a folder. Give it with download in the same wait. A failed move can be retried. If the source is missing, the move fails and the next wait advances. The client supplies absolute paths. No .. component.; needs download = true
      timeout_ms: whole number 1 to 600000; milliseconds; Omit for 10000 on page conditions, 30000 with download, 60000 with for human-done.
      for: one of human-done; Wait for human handback instead of page conditions.; not with target; not with state; not with text; not with url; not with load = true; not with fn; not with main_world = true; not with download = true; not with tab; not with save_as
      At least one of: target, text, url, load, fn, download, for
  With command eval: Evaluate a script in isolation or in the page's main world. Scripts can change the page. Page variables need main_world.
    options: object; Use only the fields of this command.; required
      expression: text; JavaScript expression. The default isolated world cannot see page globals.; required
      main_world: true or false; Run in the page's own world. The page can observe changes. With wait this needs fn.; default false
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
      timeout_ms: whole number 1 to 600000; milliseconds; Time budget for this operation. A timeout after input can leave partial effects.; default 10000
  With command screenshot: Capture a PNG of the viewport or full page. Inline returns base64. Otherwise saves a numbered artifact unless output is set.
    options: object; Use only the fields of this command.
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
      output: text; File path. Replaces an existing file. The client supplies absolute paths.
      full: true or false; Capture beyond the viewport.; default false
      inline: true or false; Include base64 in the result.; default false
  With command get: Read a page property or target attribute. URL and title take no target. Other properties require one. Count needs a selector, attr a name.
    options: object; Use only the fields of this command.; required
      property: one of url, title, text, value, html, attr, count; text includes hidden content. For checkbox or radio, value gives the attribute. Read state with snapshot. attr needs a name and count a selector.; required
      target: text; @eN from a snapshot, css=selector, text=substring or role=button[name="Save"]. First match wins in document order. Check with get count. Quoted text is exact and case-sensitive, unquoted ignores case. CSS sees only the main document. For frames and shadow roots use @eN, text= or role= with name, exact or level. Use @fN for scope only. Refs start at 1 with at most nine digits and no leading zero.
      tab: text; tN from tab list, N from 1 to 999999999. Defaults to the active tab unless required.
      attr: text; Attribute name for attr.; needs property = attr
      gen: whole number at least 1; Snapshot generation for @eN only. Changes on main document load. Mismatch refuses input with stale_ref. Ignored for selectors or without a target.
Error policy_blocked: Site or script limits, .. in a path or password value or HTML. Choose an allowed site or read, or omit parent path components.
Error human_required: A person has control or a gate is pending. Wait for handback, then read again.
Example: browser {"action":"command","command":"open","engine":"chromium","options":{"url":"about:blank"}}
Example: browser {"action":"command","command":"snapshot","engine":"chromium"}
Example: browser {"action":"command","command":"click","engine":"chromium","options":{"target":"@e1"}}
Command: none, MCP only

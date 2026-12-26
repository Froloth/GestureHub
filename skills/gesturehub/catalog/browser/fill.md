# browser fill

Generated from the catalog by `scripts/generate-reference.sh`. Do not edit.

## browser fill: Replace text or choose a menu option by element number.
Changes: Replace text or choose a menu option by element number.
Destroys: Replaces the previous contents.
The result proves: The engine sent the requested input.
Not checked: Check the resulting value. A missing number is refused. Text is sent as entered. Ask the person to enter a password privately.
Limits: elements shown: 500
  engine: one of chromium, webkit, devtools, extension, apple_events; required; old spelling automated_chrome for chromium
  element: whole number at least 0; Number printed by page. Never an @eN ref.; required
  text: text, may be empty; Replacement text. Empty string clears.
  option: text, may be empty; Menu value or label. Sends scripted input and change events. An unknown option leaves the selection unchanged. The error lists up to 100 enabled options, each value and label cut at 80 characters.
  queue_seconds: number 0 to 120; seconds; Maximum wait for another writer. This is separate from the page timeout.; default 15; old spelling wait
  read: true or false; Append the page. A failed read can follow successful input.; default false
  text_limit: whole number at least 0; UTF-16 code units; 0 or more. Zero hides text. … marks cuts.; default 4000; needs read = true
  tree: one of delta, full; Delta compares with the last read of this document. Full prints all retained elements.; default delta; needs read = true
  Exactly one of: text, or option
  With engine chromium: Pinned Chromium shares sessions with legacy automated_chrome and browserctl. An open session refuses a different executable, profile or presentation. Both tabs and open start a missing session with the requested profile and presentation. Sessions started without a profile by automated_chrome or browserctl open are temporary. Text uses a hit test. Menu selection uses scripted events. The opening client sets session limits, even on first use. Conflicting limits refuse reuse. Start the MCP server with BROWSERHUB_ALLOW_DOMAINS and BROWSERHUB_DENY_DOMAINS (comma or space lists) or BROWSERHUB_NO_EVAL=1. In a shell, browserctl session open accepts --allow-domain and --deny-domain (repeatable) and --no-eval. Deny wins. No-eval blocks js, eval and wait fn. Domain rules check the main page before and after reads. They do not block frames or requests of an allowed page. While a tab has a route rule, frames from denied hosts can fail to load. A denied site can receive a request before a click or script is rejected. Only pages the call moved or opened can be blanked. In a connected browser this includes popups traced to the source tab. Existing denied pages and unrelated tabs stay intact. Denied pages refuse reads, reload and input, even from a person, except button release. You can still list tabs or open an allowed URL, even with a dialog. Idle sessions close after 1800 seconds by default, losing temporary storage. Human control pauses the timer. The launcher disables AutomationControlled. Sites can still detect automation. A dialog can block page actions. A click opening one was sent. Do not repeat it. Use chromium command dialog dismiss or, on an allowed page, dialog accept. For files use chromium command upload or download list. human_required or a policy refusal may follow sent input. Check the result before retrying. In a pinned session use chromium command select.
    session: text, at most 64 bytes; ASCII letters, digits, dot, underscore or hyphen. No leading dot.; default default
    profile: text, at most 32 bytes; private loses storage on close. A name persists and is exclusive. Use ASCII letters, digits, - or _, never the reserved bh-auto- prefix. Omit for a persistent profile when creating a session. An open session keeps its profile, even a temporary one.
    presentation: one of visible, offscreen; Offscreen when first opened unless visible is requested. Omit to keep an existing mode. Quit before changing mode or profile.
    ref: text; Paste the page ref. It binds the backend, session, control generation and document. Without it, the same connection must have read this page.
    Needs engine: chromium; state: pinned Chromium executable; state: agent control, re-read page after handback
  With engine webkit: Input requires a visible WebKit session. WKWebView, separate from Safari. With agent control, alerts close, confirms answer false and prompts return null. Results include the dialog kind, text and answer. No network inspection. Offscreen click and fill are refused. Choose visible. Cannot enforce client domain or script limits. Idle sessions close after 1800 seconds by default, losing temporary storage. Human control pauses the timer. No CAPTCHA detection, file attachment or download tracking. Ask a person.
    session: text, at most 64 bytes; ASCII letters, digits, dot, underscore or hyphen. No leading dot.; default default
    profile: text, at most 32 bytes; private loses storage on close. A name persists and is exclusive. Use ASCII letters, digits, - or _, never the reserved bh-auto- prefix. Omit for a persistent profile when creating a session. An open session keeps its profile, even a temporary one.
    presentation: one of visible; Offscreen when first opened unless visible is requested. Omit to keep an existing mode. Quit before changing mode or profile.
    ref: text; Paste the page ref. It binds the backend, session, control generation and document. Without it, the same connection must have read this page.
    Needs engine: webkit; state: visible page; state: agent control, re-read page after handback
  With engine devtools: Even tabs opens visible Google Chrome with a separate persistent profile and loopback port. Sites can detect automation. If tabs shows no *, use open or select_tab before page commands. Text uses a hit test. Menu selection uses scripted events. Cannot enforce client domain or script limits. A dialog blocks page calls. After timeout ask a person to close it. Do not repeat input. No CAPTCHA detection, file attachment or download tracking. Ask a person.
    ref: text; Use the ref from page to reject another document.
    Needs engine: devtools; approval: the person allows Google Chrome (devtools) once for each session, or for always; state: Google Chrome installed
  With engine extension: Connect the extension in the target Chrome profile first. Signed-in Chrome. Starts on the active tab of the last used window and stays there when the user switches. Check * in tabs and change it with select_tab. If the user cancels Chrome's debugging bar, that tab is refused. Tell the user. Text uses a hit test. Menu selection uses scripted events. Cannot enforce client domain or script limits. A dialog blocks page calls. After timeout ask a person to close it. Do not repeat input. No CAPTCHA detection, file attachment or download tracking. Ask a person.
    extension_profile: text; Connected Chrome extension profile ID. Omit to get IDs in the error if several are connected.; old spelling profile
    ref: text; Use the ref from page to reject another document.
    Needs engine: extension; approval: the person allows Google Chrome once for each session, or for always; state: connected extension and native host
  With engine apple_events: Page actions need JavaScript from Apple Events. If off, ask the user to allow it. Without it only tabs and navigation work, except back and forward in Safari. Readiness is unchecked when off. Input can raise the window and uses real keys and mouse. Read page first in the same front window. Text needs an ASCII input source. No newline in a one-line field. Cannot enforce client domain or script limits. A dialog blocks page calls. After timeout ask a person to close it. Do not repeat input. No CAPTCHA detection, file attachment or download tracking. Ask a person.
    browser: text; Chrome, Safari, Chromium, Brave, Edge, Vivaldi, Arc, Opera, a local app name or a compatible bundle ID. Firefox cannot execute JavaScript through Apple Events.; default chrome
    ref: text; Use the ref from page to reject another document.
    Needs engine: apple_events; approval: the person allows the browser once for each session, or for always; permission: Automation for the chosen application; state: JavaScript from Apple Events allowed in the browser; permission: Accessibility, except with option; state: uncovered browser window, except with option
Error stale_ref: Document or control changed. Read page and use its new ref.
Error refused: Target hidden, moved or covered. Show the tab and clear any overlay.
Error human_required: A person has control, or chromium needs a human check. Ask them to give the session back, then read page again. In chromium, browser command wait with for human-done waits for it. In webkit no call waits; browser control tells who has it.
Example: browser {"action":"fill","element":2,"engine":"chromium","text":"Hello"}
Example: browser {"action":"fill","element":3,"engine":"chromium","option":"Blue"}
Example: browser {"action":"fill","element":2,"engine":"webkit","presentation":"visible","text":"Hello"}
Command: none, MCP only

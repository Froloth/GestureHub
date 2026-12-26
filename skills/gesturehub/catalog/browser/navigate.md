# browser navigate

Generated from the catalog by `scripts/generate-reference.sh`. Do not edit.

## browser navigate: Load a URL in the current tab.
Changes: Load a URL in the current tab.
Destroys: Unsaved form input can be lost.
The result proves: The engine accepted the request.
Not checked: Form edits may be lost. Read the destination to check redirects. A readiness timeout is no error. Its answer has effect sent. Check tabs, then wait or page before retrying.
Limits: elements shown: 500; readiness check after navigation: 15 seconds
  engine: one of chromium, webkit, devtools, extension, apple_events; required; old spelling automated_chrome for chromium
  url: text; Include the scheme, e.g. https://example.org/.; required
  queue_seconds: number 0 to 120; seconds; Maximum wait for another writer. This is separate from the page timeout.; default 15; old spelling wait
  read: true or false; Append the page. A failed read can follow successful input.; default false
  text_limit: whole number at least 0; UTF-16 code units; 0 or more. Zero hides text. … marks cuts.; default 4000; needs read = true
  tree: one of delta, full; Delta compares with the last read of this document. Full prints all retained elements.; default delta; needs read = true
  With engine chromium: Pinned Chromium shares sessions with legacy automated_chrome and browserctl. An open session refuses a different executable, profile or presentation. Both tabs and open start a missing session with the requested profile and presentation. Sessions started without a profile by automated_chrome or browserctl open are temporary. Only http, https or about:blank. The opening client sets session limits, even on first use. Conflicting limits refuse reuse. Start the MCP server with BROWSERHUB_ALLOW_DOMAINS and BROWSERHUB_DENY_DOMAINS (comma or space lists) or BROWSERHUB_NO_EVAL=1. In a shell, browserctl session open accepts --allow-domain and --deny-domain (repeatable) and --no-eval. Deny wins. No-eval blocks js, eval and wait fn. Domain rules check the main page before and after reads. They do not block frames or requests of an allowed page. While a tab has a route rule, frames from denied hosts can fail to load. A denied site can receive a request before a click or script is rejected. Only pages the call moved or opened can be blanked. In a connected browser this includes popups traced to the source tab. Existing denied pages and unrelated tabs stay intact. Denied pages refuse reads, reload and input, even from a person, except button release. You can still list tabs or open an allowed URL, even with a dialog. Idle sessions close after 1800 seconds by default, losing temporary storage. Human control pauses the timer. The launcher disables AutomationControlled. Sites can still detect automation. A dialog can block page actions. A click opening one was sent. Do not repeat it. Use chromium command dialog dismiss or, on an allowed page, dialog accept. For files use chromium command upload or download list. human_required or a policy refusal may follow sent input. Check the result before retrying.
    session: text, at most 64 bytes; ASCII letters, digits, dot, underscore or hyphen. No leading dot.; default default
    profile: text, at most 32 bytes; private loses storage on close. A name persists and is exclusive. Use ASCII letters, digits, - or _, never the reserved bh-auto- prefix. Omit for a persistent profile when creating a session. An open session keeps its profile, even a temporary one.
    presentation: one of visible, offscreen; Offscreen when first opened unless visible is requested. Omit to keep an existing mode. Quit before changing mode or profile.
    Needs engine: chromium; state: pinned Chromium executable; state: agent control, re-read page after handback
  With engine webkit: WKWebView, separate from Safari. With agent control, alerts close, confirms answer false and prompts return null. Results include the dialog kind, text and answer. No network inspection. Only http, https or about:blank. Cannot enforce client domain or script limits. Idle sessions close after 1800 seconds by default, losing temporary storage. Human control pauses the timer. No CAPTCHA detection, file attachment or download tracking. Ask a person.
    session: text, at most 64 bytes; ASCII letters, digits, dot, underscore or hyphen. No leading dot.; default default
    profile: text, at most 32 bytes; private loses storage on close. A name persists and is exclusive. Use ASCII letters, digits, - or _, never the reserved bh-auto- prefix. Omit for a persistent profile when creating a session. An open session keeps its profile, even a temporary one.
    presentation: one of visible, offscreen; Offscreen when first opened unless visible is requested. Omit to keep an existing mode. Quit before changing mode or profile.
    Needs engine: webkit; state: agent control, re-read page after handback
  With engine devtools: Even tabs opens visible Google Chrome with a separate persistent profile and loopback port. Sites can detect automation. If tabs shows no *, use open or select_tab before page commands. Cannot enforce client domain or script limits. A dialog blocks page calls. After timeout ask a person to close it. Do not repeat input. No CAPTCHA detection, file attachment or download tracking. Ask a person.
    Needs engine: devtools; approval: the person allows Google Chrome (devtools) once for each session, or for always; state: Google Chrome installed
  With engine extension: Signed-in Chrome. Starts on the active tab of the last used window and stays there when the user switches. Check * in tabs and change it with select_tab. If the user cancels Chrome's debugging bar, that tab is refused. Tell the user. Cannot enforce client domain or script limits. A dialog blocks page calls. After timeout ask a person to close it. Do not repeat input. No CAPTCHA detection, file attachment or download tracking. Ask a person.
    extension_profile: text; Connected Chrome extension profile ID. Omit to get IDs in the error if several are connected.; old spelling profile
    Needs engine: extension; approval: the person allows Google Chrome once for each session, or for always; state: connected extension and native host
  With engine apple_events: Page actions need JavaScript from Apple Events. If off, ask the user to allow it. Without it only tabs and navigation work, except back and forward in Safari. Readiness is unchecked when off. Input can raise the window and uses real keys and mouse. Cannot enforce client domain or script limits. A dialog blocks page calls. After timeout ask a person to close it. Do not repeat input. No CAPTCHA detection, file attachment or download tracking. Ask a person.
    browser: text; Chrome, Safari, Chromium, Brave, Edge, Vivaldi, Arc, Opera, a local app name or a compatible bundle ID. Firefox cannot execute JavaScript through Apple Events.; default chrome
    Needs engine: apple_events; approval: the person allows the browser once for each session, or for always; permission: Automation for the chosen application
Error human_required: A person has control, or chromium needs a human check. Ask them to give the session back, then read page again. In chromium, browser command wait with for human-done waits for it. In webkit no call waits; browser control tells who has it.
Example: browser {"action":"navigate","engine":"chromium","url":"https://example.org/"}
Example: browser {"action":"navigate","engine":"webkit","url":"https://example.org/"}
Example: browser {"action":"navigate","engine":"devtools","url":"https://example.org/"}
Command: none, MCP only

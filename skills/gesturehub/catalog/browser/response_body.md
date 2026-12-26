# browser response_body

Generated from the catalog by `scripts/generate-reference.sh`. Do not edit.

## browser response_body: Read one retained network response by request ID. Unavailable on webkit, apple_events. For Google Chrome use extension on that tab. Else use a separate chromium session. Read network for IDs.
The result proves: At most the first 20000 characters, or an estimated size for a binary response.
Not checked: May contain secrets. A size gives no bytes.
Limits: body: 20000 characters
  engine: one of chromium, extension, devtools; required; old spelling automated_chrome for chromium
  request_id: text; ID from network on this tab.; required
  With engine chromium: Pinned Chromium shares sessions with legacy automated_chrome and browserctl. An open session refuses a different executable, profile or presentation. Both tabs and open start a missing session with the requested profile and presentation. Sessions started without a profile by automated_chrome or browserctl open are temporary. The opening client sets session limits, even on first use. Conflicting limits refuse reuse. Start the MCP server with BROWSERHUB_ALLOW_DOMAINS and BROWSERHUB_DENY_DOMAINS (comma or space lists) or BROWSERHUB_NO_EVAL=1. In a shell, browserctl session open accepts --allow-domain and --deny-domain (repeatable) and --no-eval. Deny wins. No-eval blocks js, eval and wait fn. Domain rules check the main page before and after reads. They do not block frames or requests of an allowed page. While a tab has a route rule, frames from denied hosts can fail to load. A denied site can receive a request before a click or script is rejected. Only pages the call moved or opened can be blanked. In a connected browser this includes popups traced to the source tab. Existing denied pages and unrelated tabs stay intact. Denied pages refuse reads, reload and input, even from a person, except button release. You can still list tabs or open an allowed URL, even with a dialog. Idle sessions close after 1800 seconds by default, losing temporary storage. Human control pauses the timer. The launcher disables AutomationControlled. Sites can still detect automation. A dialog can block page actions. A click opening one was sent. Do not repeat it. Use chromium command dialog dismiss or, on an allowed page, dialog accept. For files use chromium command upload or download list.
    session: text, at most 64 bytes; ASCII letters, digits, dot, underscore or hyphen. No leading dot.; default default
    profile: text, at most 32 bytes; private loses storage on close. A name persists and is exclusive. Use ASCII letters, digits, - or _, never the reserved bh-auto- prefix. Omit for a persistent profile when creating a session. An open session keeps its profile, even a temporary one.
    presentation: one of visible, offscreen; Offscreen when first opened unless visible is requested. Omit to keep an existing mode. Quit before changing mode or profile.
    Needs engine: chromium; state: pinned Chromium executable; state: agent control, re-read page after handback
  With engine extension: Signed-in Chrome. Starts on the active tab of the last used window and stays there when the user switches. Check * in tabs and change it with select_tab. If the user cancels Chrome's debugging bar, that tab is refused. Tell the user. Cannot enforce client domain or script limits. A dialog blocks page calls. After timeout ask a person to close it. Do not repeat input. No CAPTCHA detection, file attachment or download tracking. Ask a person.
    extension_profile: text; Connected Chrome extension profile ID. Omit to get IDs in the error if several are connected.; old spelling profile
    Needs engine: extension; approval: the person allows Google Chrome once for each session, or for always; state: connected extension and native host
  With engine devtools: Even tabs opens visible Google Chrome with a separate persistent profile and loopback port. Sites can detect automation. If tabs shows no *, use open or select_tab before page commands. Cannot enforce client domain or script limits. A dialog blocks page calls. After timeout ask a person to close it. Do not repeat input. No CAPTCHA detection, file attachment or download tracking. Ask a person.
    Needs engine: devtools; approval: the person allows Google Chrome (devtools) once for each session, or for always; state: Google Chrome installed
Error human_required: A person has control, or chromium needs a human check. Ask them to give the session back, then read page again. In chromium, browser command wait with for human-done waits for it.
Example: browser {"action":"response_body","engine":"chromium","request_id":"15.1"}
Example: browser {"action":"response_body","engine":"extension","request_id":"15.1"}
Example: browser {"action":"response_body","engine":"devtools","request_id":"15.1"}
Command: none, MCP only

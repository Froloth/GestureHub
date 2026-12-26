# browser quit

Generated from the catalog by `scripts/generate-reference.sh`. Do not edit.

## browser quit: Close an owned browser or session. Unavailable on extension, apple_events. Use close_tab for one tab or quit the app yourself.
Changes: Close an owned browser or session.
Destroys: Unsaved form input can be lost.
The result proves: The close operation returned.
Not checked: Named profiles persist. Temporary storage and unsent edits can be lost.
  engine: one of chromium, webkit, devtools; required; old spelling automated_chrome for chromium
  queue_seconds: number 0 to 120; seconds; Maximum wait for another writer. This is separate from the page timeout.; default 15; old spelling wait
  With engine chromium: Pinned Chromium shares sessions with legacy automated_chrome and browserctl. An open session refuses a different executable, profile or presentation. Both tabs and open start a missing session with the requested profile and presentation. Sessions started without a profile by automated_chrome or browserctl open are temporary. The opening client sets session limits, even on first use. Conflicting limits refuse reuse. Start the MCP server with BROWSERHUB_ALLOW_DOMAINS and BROWSERHUB_DENY_DOMAINS (comma or space lists) or BROWSERHUB_NO_EVAL=1. In a shell, browserctl session open accepts --allow-domain and --deny-domain (repeatable) and --no-eval. Deny wins. No-eval blocks js, eval and wait fn. Domain rules check the main page before and after reads. They do not block frames or requests of an allowed page. While a tab has a route rule, frames from denied hosts can fail to load. A denied site can receive a request before a click or script is rejected. Only pages the call moved or opened can be blanked. In a connected browser this includes popups traced to the source tab. Existing denied pages and unrelated tabs stay intact. Denied pages refuse reads, reload and input, even from a person, except button release. You can still list tabs or open an allowed URL, even with a dialog. Idle sessions close after 1800 seconds by default, losing temporary storage. Human control pauses the timer. The launcher disables AutomationControlled. Sites can still detect automation. A dialog can block page actions. A click opening one was sent. Do not repeat it. Use chromium command dialog dismiss or, on an allowed page, dialog accept. For files use chromium command upload or download list.
    session: text, at most 64 bytes; ASCII letters, digits, dot, underscore or hyphen. No leading dot.; default default
    profile: text, at most 32 bytes; private loses storage on close. A name persists and is exclusive. Use ASCII letters, digits, - or _, never the reserved bh-auto- prefix. Omit for a persistent profile when creating a session. An open session keeps its profile, even a temporary one.
    presentation: one of visible, offscreen; Offscreen when first opened unless visible is requested. Omit to keep an existing mode. Quit before changing mode or profile.
    Needs engine: chromium; state: pinned Chromium executable; state: open session; state: agent control, re-read page after handback
  With engine webkit: WKWebView, separate from Safari. With agent control, alerts close, confirms answer false and prompts return null. Results include the dialog kind, text and answer. No network inspection. Cannot enforce client domain or script limits. Idle sessions close after 1800 seconds by default, losing temporary storage. Human control pauses the timer. No CAPTCHA detection, file attachment or download tracking. Ask a person.
    session: text, at most 64 bytes; ASCII letters, digits, dot, underscore or hyphen. No leading dot.; default default
    profile: text, at most 32 bytes; private loses storage on close. A name persists and is exclusive. Use ASCII letters, digits, - or _, never the reserved bh-auto- prefix. Omit for a persistent profile when creating a session. An open session keeps its profile, even a temporary one.
    presentation: one of visible, offscreen; Offscreen when first opened unless visible is requested. Omit to keep an existing mode. Quit before changing mode or profile.
    Needs engine: webkit; state: open session; state: agent control, re-read page after handback
  With engine devtools: Even tabs opens visible Google Chrome with a separate persistent profile and loopback port. Sites can detect automation. If tabs shows no *, use open or select_tab before page commands. Cannot enforce client domain or script limits. A dialog blocks page calls. After timeout ask a person to close it. Do not repeat input. No CAPTCHA detection, file attachment or download tracking. Ask a person.
    Needs engine: devtools; approval: the person allows Google Chrome (devtools) once for each session, or for always; state: Google Chrome installed
Error human_required: A person has control, or chromium needs a human check. Ask them to give the session back, then read page again. In chromium, browser command wait with for human-done waits for it. In webkit no call waits; browser control tells who has it.
Example: browser {"action":"quit","engine":"chromium"}
Example: browser {"action":"quit","engine":"webkit"}
Example: browser {"action":"quit","engine":"devtools"}
Command: none, MCP only

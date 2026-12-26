# webinspector

Inspect a web page in an app on a leased simulator or allowed USB device. Start with list.

Generated from the catalog by `scripts/generate-reference.sh`. Do not edit.

## webinspector list: Discover inspectable pages and connection errors without opening a page
Changes: Connects to Web Inspector services on booted simulators and USB devices. No lease or allowance needed.
Not checked: that an empty result means there are no pages. Discovery failures can omit devices.
On iOS 16.4 and later an app web view can be missing until the app sets isInspectable to true. Safari pages do not need this. An empty list can also mean that the simulator is off, or that the USB device does not trust this Mac or has Web Inspector off in the settings of Safari. appActive tells whether the app is in front. inspectorAttached tells whether another inspector such as Safari has the page open. Known secrets in page URLs show as <hidden>. A paused simulator can give no pages. device frozen lists paused simulators. This call wakes only simulators leased by this connection. If device matches a running simulator or exactly names a stopped one, no USB device is contacted. Otherwise discovery asks USB devices for their names unless restricted to a simulator.
Limits: listing wait for a simulator: 12 s; listing wait for USB: 3 s
  device: text; Part of a simulator UDID, USB serial or device name, ignoring case
Example: webinspector {"action":"list"}
Command: gesturectl webinspector
Command: gesturectl webinspector list [--device <value>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --json (The result as JSON, where the command has one)

## webinspector eval: Run JavaScript in the live page of an inspectable web view. Code can change the page or send requests
Needs engine: Web Inspector; state: exactly one inspectable page on a booted simulator or trusted USB device. The app must be in front and its web view on screen. Otherwise the command can time out. Use webinspector list and an exact page ref if several match.
The result proves: the returned value or description, unredacted
Not checked: later asynchronous effects
Leaves out: the debugger with breakpoints, the timeline and the storage view of Web Inspector in Safari
A paused simulator can give no pages. device frozen lists paused simulators. This call wakes only simulators leased by this connection. If device matches a running simulator or exactly names a stopped one, no USB device is contacted. Otherwise discovery asks USB devices for their names unless restricted to a simulator. Lease the unprotected simulator on this connection, or use physical allow first for USB. A token restricts discovery to simulators and selects its simulator when device is absent. Only writes to USB pages wait for a turn. Command time starts after admission.
Limits: listing wait for a simulator: 12 s; listing wait for USB: 3 s; ordinary protocol command: 15 s; wait for another writer of this device: 60 s; Promise wait: 60 s
  device: text; Part of a simulator UDID, USB serial or device name, ignoring case
  app: text; Part of the app name, bundle ID or inspector app ID, ignoring case
  page: text; Exact ref from list, otherwise part of the title or redacted URL, ignoring case
  token: text; For simulator pages only. Omit when the connection already holds that simulator's lease
  code: text; Nonempty JavaScript expression; required
  await: true or false; Wait for the Promise the code returns, for example fetch("/x").then(r => r.status). Use this only for a Promise. Another object comes back as a description instead of its value; default false
Example: webinspector {"action":"eval","page":"Home","token":"T","code":"document.title"}
Command: gesturectl webinspector eval [--device <value>] [--app <value>] [--page <value>] <code...> [--await]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --json (The result as JSON, where the command has one)

## webinspector navigate: Request navigation of an inspectable web view by assigning window.location.href
Needs engine: Web Inspector; state: exactly one inspectable page on a booted simulator or trusted USB device. The app must be in front and its web view on screen. Otherwise the command can time out. Use webinspector list and an exact page ref if several match.
Changes: May discard unsaved page data
The result proves: the request was sent. A script that throws is an error
Not checked: whether loading finished. Check document.readyState and location.href with eval
A paused simulator can give no pages. device frozen lists paused simulators. This call wakes only simulators leased by this connection. If device matches a running simulator or exactly names a stopped one, no USB device is contacted. Otherwise discovery asks USB devices for their names unless restricted to a simulator. Lease the unprotected simulator on this connection, or use physical allow first for USB. A token restricts discovery to simulators and selects its simulator when device is absent. Only writes to USB pages wait for a turn. Command time starts after admission.
Limits: listing wait for a simulator: 12 s; listing wait for USB: 3 s; ordinary protocol command: 15 s; wait for another writer of this device: 60 s
  device: text; Part of a simulator UDID, USB serial or device name, ignoring case
  app: text; Part of the app name, bundle ID or inspector app ID, ignoring case
  page: text; Exact ref from list, otherwise part of the title or redacted URL, ignoring case
  token: text; For simulator pages only. Omit when the connection already holds that simulator's lease
  url: text; Destination URL; required
Example: webinspector {"action":"navigate","page":"Home","token":"T","url":"https://example.org"}
Command: gesturectl webinspector navigate [--device <value>] [--app <value>] [--page <value>] <url>
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --json (The result as JSON, where the command has one)

## webinspector reload: Request a reload of the page in an inspectable web view
Needs engine: Web Inspector; state: exactly one inspectable page on a booted simulator or trusted USB device. The app must be in front and its web view on screen. Otherwise the command can time out. Use webinspector list and an exact page ref if several match.
Changes: May discard unsaved page data
The result proves: the request was sent. A script that throws is an error
Not checked: whether loading finished. Check document.readyState and location.href with eval
A paused simulator can give no pages. device frozen lists paused simulators. This call wakes only simulators leased by this connection. If device matches a running simulator or exactly names a stopped one, no USB device is contacted. Otherwise discovery asks USB devices for their names unless restricted to a simulator. Lease the unprotected simulator on this connection, or use physical allow first for USB. A token restricts discovery to simulators and selects its simulator when device is absent. Only writes to USB pages wait for a turn. Command time starts after admission.
Limits: listing wait for a simulator: 12 s; listing wait for USB: 3 s; ordinary protocol command: 15 s; wait for another writer of this device: 60 s
  device: text; Part of a simulator UDID, USB serial or device name, ignoring case
  app: text; Part of the app name, bundle ID or inspector app ID, ignoring case
  page: text; Exact ref from list, otherwise part of the title or redacted URL, ignoring case
  token: text; For simulator pages only. Omit when the connection already holds that simulator's lease
Example: webinspector {"action":"reload","page":"Home","token":"T"}
Command: gesturectl webinspector reload [--device <value>] [--app <value>] [--page <value>]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --json (The result as JSON, where the command has one)

## webinspector screenshot: Capture the visible viewport of an inspectable web view, excluding native app controls
Needs engine: Web Inspector; state: exactly one inspectable page on a booted simulator or trusted USB device. The app must be in front and its web view on screen. Otherwise the command can time out. Use webinspector list and an exact page ref if several match.
Not checked: content outside the viewport
Leaves out: the page below the viewport
A paused simulator can give no pages. device frozen lists paused simulators. This call wakes only simulators leased by this connection. If device matches a running simulator or exactly names a stopped one, no USB device is contacted. Otherwise discovery asks USB devices for their names unless restricted to a simulator. Lease the unprotected simulator on this connection, or use physical allow first for USB. A token restricts discovery to simulators and selects its simulator when device is absent. Returns a JPEG when conversion works, otherwise the original image.
Limits: listing wait for a simulator: 12 s; listing wait for USB: 3 s; ordinary protocol command: 15 s; each viewport dimension: 16384 CSS pixels
  device: text; Part of a simulator UDID, USB serial or device name, ignoring case
  app: text; Part of the app name, bundle ID or inspector app ID, ignoring case
  page: text; Exact ref from list, otherwise part of the title or redacted URL, ignoring case
  token: text; For simulator pages only. Omit when the connection already holds that simulator's lease
Example: webinspector {"action":"screenshot","page":"Home","token":"T"}
Command: gesturectl webinspector screenshot [--device <value>] [--app <value>] [--page <value>] <file>
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --json (The result as JSON, where the command has one)

## webinspector console: Collect console messages of an inspectable web view
Needs engine: Web Inspector; state: exactly one inspectable page on a booted simulator or trusted USB device. The app must be in front and its web view on screen. Otherwise the command can time out. Use webinspector list and an exact page ref if several match.
Changes: Known secrets in URLs, headers, console text and JSON bodies show as <hidden> or as a length. No option of this action shows them.
Not checked: a complete history or removal of every secret. Treat output as sensitive.
A paused simulator can give no pages. device frozen lists paused simulators. This call wakes only simulators leased by this connection. If device matches a running simulator or exactly names a stopped one, no USB device is contacted. Otherwise discovery asks USB devices for their names unless restricted to a simulator. Lease the unprotected simulator on this connection, or use physical allow first for USB. A token restricts discovery to simulators and selects its simulator when device is absent. Only writes to USB pages wait for a turn. Command time starts after admission. Optional navigation or reload changes the page after capture starts and may lose unsaved data.
Limits: listing wait for a simulator: 12 s; listing wait for USB: 3 s; ordinary protocol command: 15 s; wait for another writer of this device: 60 s
  device: text; Part of a simulator UDID, USB serial or device name, ignoring case
  app: text; Part of the app name, bundle ID or inspector app ID, ignoring case
  page: text; Exact ref from list, otherwise part of the title or redacted URL, ignoring case
  token: text; For simulator pages only. Omit when the connection already holds that simulator's lease
  seconds: number 0.5 to 60; seconds; Collection time after setup; default 5
  reload: true or false; Reload this page after enabling collection; default false
  navigate_url: text; Navigate to this URL after enabling collection; not with reload = true; old spelling url
Example: webinspector {"action":"console","page":"Home","token":"T","seconds":5,"reload":true}
Command: gesturectl webinspector console [--device <value>] [--app <value>] [--page <value>] [--seconds <value>] [--reload-page]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --json (The result as JSON, where the command has one)

## webinspector network: Collect web requests of an inspectable web view, with redirects, response status and failures
Needs engine: Web Inspector; state: exactly one inspectable page on a booted simulator or trusted USB device. The app must be in front and its web view on screen. Otherwise the command can time out. Use webinspector list and an exact page ref if several match.
Changes: Known secrets in URLs, headers, console text and JSON bodies show as <hidden> or as a length. No option of this action shows them.
Not checked: a complete history or removal of every secret. Treat output as sensitive.
Leaves out: request bodies, blocking, fake answers and slow connections
A paused simulator can give no pages. device frozen lists paused simulators. This call wakes only simulators leased by this connection. If device matches a running simulator or exactly names a stopped one, no USB device is contacted. Otherwise discovery asks USB devices for their names unless restricted to a simulator. Lease the unprotected simulator on this connection, or use physical allow first for USB. A token restricts discovery to simulators and selects its simulator when device is absent. Only writes to USB pages wait for a turn. Command time starts after admission. Optional navigation or reload changes the page after capture starts and may lose unsaved data.
Limits: listing wait for a simulator: 12 s; listing wait for USB: 3 s; ordinary protocol command: 15 s; wait for another writer of this device: 60 s; response text per body: 500 characters; extra wait per body: 5 s
  device: text; Part of a simulator UDID, USB serial or device name, ignoring case
  app: text; Part of the app name, bundle ID or inspector app ID, ignoring case
  page: text; Exact ref from list, otherwise part of the title or redacted URL, ignoring case
  token: text; For simulator pages only. Omit when the connection already holds that simulator's lease
  seconds: number 0.5 to 60; seconds; Collection time after setup; default 5
  reload: true or false; Reload this page after enabling collection; default false
  navigate_url: text; Navigate to this URL after enabling collection; not with reload = true; old spelling url
  headers: true or false; Include request and response headers with known sensitive names masked; default false
  bodies: true or false; Try to read XHR and Fetch response bodies after capture. Each body is an entry of its own in the result, not a part of the line of its request. Missing bodies are skipped and base64 is shown as a length. No request bodies; default false
Example: webinspector {"action":"network","page":"Home","token":"T","seconds":5,"reload":true}
Command: gesturectl webinspector network [--device <value>] [--app <value>] [--page <value>] [--seconds <value>] [--reload-page] [--headers] [--bodies]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --json (The result as JSON, where the command has one)

## webinspector cookies: Read, but not change, the cookies of the page in an inspectable web view, including HttpOnly flags. Values are hidden except for their lengths
Needs engine: Web Inspector; state: exactly one inspectable page on a booted simulator or trusted USB device. The app must be in front and its web view on screen. Otherwise the command can time out. Use webinspector list and an exact page ref if several match.
Leaves out: setting and deleting cookies
A paused simulator can give no pages. device frozen lists paused simulators. This call wakes only simulators leased by this connection. If device matches a running simulator or exactly names a stopped one, no USB device is contacted. Otherwise discovery asks USB devices for their names unless restricted to a simulator. Lease the unprotected simulator on this connection, or use physical allow first for USB. A token restricts discovery to simulators and selects its simulator when device is absent.
Limits: listing wait for a simulator: 12 s; listing wait for USB: 3 s; ordinary protocol command: 15 s
  device: text; Part of a simulator UDID, USB serial or device name, ignoring case
  app: text; Part of the app name, bundle ID or inspector app ID, ignoring case
  page: text; Exact ref from list, otherwise part of the title or redacted URL, ignoring case
  token: text; For simulator pages only. Omit when the connection already holds that simulator's lease
  name: text; Any part of the cookie name, ignoring case, not only the exact name
  values: true or false; Show cookie values. They can contain session credentials. Ask the person first; default false
Example: webinspector {"action":"cookies","page":"Home","token":"T","name":"session"}
Command: gesturectl webinspector cookies [--device <value>] [--app <value>] [--page <value>] [--cookie <value>] [--values]
Options of every gesturectl command: --udid <value> (Simulator UDID or name), --lease <value> (Token from lease acquire or a live MCP connection), --wait <value> (Longest wait for a temporary lease), --json (The result as JSON, where the command has one)

## webinspector full_page (does not exist): Capture a full page screenshot including content below the fold in WKWebView
Reason: WebInspector captures the visible viewport only
Nearest: webinspector {"action":"screenshot","app":"org.example"}

## webinspector change_cookies (does not exist): Set, change, delete or clear cookies of a web page
Reason: No action changes cookies directly. JavaScript in eval can set document.cookie, but it cannot read or change HttpOnly cookies. Reading document.cookie with eval shows values. Ask the person first.
Nearest: webinspector {"action":"eval","app":"org.example","code":"document.cookie='theme=dark; path=/'"}

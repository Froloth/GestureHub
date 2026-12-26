# browserctl

Generated from the catalog by `scripts/generate-reference.sh`. Do not edit.

Only what `browser command` cannot do. The other 47 commands take the same options with dashes, and `--session`: `browserctl click --help`. [All commands](commands.md)

- [fill](browserctl/1.md): Replace a field or choose an option in a select.
- [cookie list](browserctl/1.md): List cookies across all sites and tabs.
- [cookie set](browserctl/1.md): Write a cookie.
- [storage list](browserctl/1.md): List Web Storage keys and values for the origin.
- [storage get](browserctl/1.md): Read a Web Storage value.
- [storage set](browserctl/1.md): Set a Web Storage value.
- [network list](browserctl/1.md): List retained HTTP requests, optionally filtering by status and URL.
- [network har](browserctl/1.md): Export the tab's recorded requests as HAR 1.2.
- [events](browserctl/1.md): Read session events or watch a live stream as NDJSON.
- [takeover](browserctl/1.md): Take control as a person.
- [handback](browserctl/1.md): Return control to the agent.
- [tui](browserctl/1.md): Open the interactive terminal browser for a person.
- [session open](browserctl/1.md): Start or reuse an automation session.
- [session list](browserctl/1.md): List running or crashed Chromium sessions.
- [session close](browserctl/1.md): Close a session.
- [session resume](browserctl/2.md): Restore a journaled session with a named profile.
- [session relaunch](browserctl/2.md): Restart an owned browser with optional mode change.
- [connect](browserctl/2.md): Attach a session to an existing loopback DevTools endpoint.
- [replay](browserctl/2.md): Run the actions in a recording against this session.
- [schema](browserctl/2.md): Print the command and JSON-RPC schema.
- [daemon status](browserctl/2.md): Inspect daemon PID, build and sessions.
- [daemon stop](browserctl/2.md): Close all browser sessions.
- [install](browserctl/2.md): Install or inspect the managed Chrome for Testing build.
- [help](browserctl/2.md): Choose a browserctl command and its environment.
- [--version](browserctl/2.md): Print the client version.
- [daemon](browserctl/2.md): Start the browser service.
- [status](browserctl/2.md): Report the browser write queue and holders.
- [mcp](browserctl/2.md): Serve the browser tool on standard input and output.
- [--native-host](browserctl/2.md): Bridge Chrome extension native messaging.
- [--batch](browserctl/2.md): Send one browser action per JSON line on stdin.
- [portal](browserctl/2.md): Open a foreground window for a person to resolve a gate in a running automation session.
- [remote pair](browserctl/2.md): Pair a phone with this Mac.
- [remote serve](browserctl/2.md): Run a bridge for paired phones.
- [remote devices](browserctl/2.md): List paired phones.
- [remote revoke](browserctl/2.md): Revoke a paired device.
- [remote help](browserctl/2.md): Show phone bridge usage.

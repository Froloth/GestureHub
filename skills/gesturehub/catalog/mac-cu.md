# mac-cu

Generated from the catalog by `scripts/generate-reference.sh`. Do not edit.

## mac-cu (command): Serve the Mac tools to one MCP client on standard input and output. It ends with the client
Not in this list. Served by command: mac-cu
Example: mac-cu
Command: mac-cu
Options of every mac-cu command: --help (Show this page and do nothing, not after --mode), -h (Show this page and do nothing, not after --mode)

## mac-cu --mode (command): Show or change the modes of the Mac tools. They are the choice of the person: nothing checks who changes them, so never do it unasked. input counts only for act. input=auto: actions go to the background, and to the foreground as a second try; input=background: never the foreground; input=foreground: always the foreground. In every mode, input of browser with the engine apple_events brings the browser to the front; the engines extension, devtools and chromium work behind. show=glow: a frame marks the app in use; show=steps: also each action and your goal; show=off: nothing. The screen shows them only with the plugin for Claude Code
Not in this list. Served by command: mac-cu --mode
  <mode=value>...: list of one of input=auto, input=background, input=foreground, show=glow, show=steps, show=off; Without one it only shows both modes. The new ones hold for all sessions and stay after a restart. Without a saved mode it is input=auto and show=glow
Example: mac-cu --mode input=background show=steps
Command: mac-cu --mode [<mode=value>...]
Options of every mac-cu command: --help (Show this page and do nothing, not after --mode), -h (Show this page and do nothing, not after --mode)

## mac-cu --status (command): Show the sessions, who holds what, who waits, and an active walkthrough
Not in this list. Served by command: mac-cu --status
  --json: flag, no value; Gives JSON with running, sessions, holders and queues, version when the app runs, and tutor when a walkthrough is active
Example: mac-cu --status --json
Command: mac-cu --status [--json]
Options of every mac-cu command: --help (Show this page and do nothing, not after --mode), -h (Show this page and do nothing, not after --mode)

## mac-cu --request-accessibility (command): Ask for the permission Accessibility. When it is missing, System Settings and a panel open for the person
Not in this list. Served by command: mac-cu --request-accessibility
Example: mac-cu --request-accessibility
Command: mac-cu --request-accessibility
Options of every mac-cu command: --help (Show this page and do nothing, not after --mode), -h (Show this page and do nothing, not after --mode)

## mac-cu --request-screen-recording (command): Ask for the permission Screen Recording. When it is missing, System Settings and a panel open for the person
Not in this list. Served by command: mac-cu --request-screen-recording
Example: mac-cu --request-screen-recording
Command: mac-cu --request-screen-recording
Options of every mac-cu command: --help (Show this page and do nothing, not after --mode), -h (Show this page and do nothing, not after --mode)

## mac-cu --check-screen-recording (command): Check the permission Screen Recording without a question. The exit code is 0 with it and 1 without it; it prints nothing
Not in this list. Served by command: mac-cu --check-screen-recording
Example: mac-cu --check-screen-recording
Command: mac-cu --check-screen-recording
Options of every mac-cu command: --help (Show this page and do nothing, not after --mode), -h (Show this page and do nothing, not after --mode)

## mac-cu --quit-daemon (command): End all sessions of the Mac tools. A running call gets at most 5 s to end. The next call opens them again
Not in this list. Served by command: mac-cu --quit-daemon
Example: mac-cu --quit-daemon
Command: mac-cu --quit-daemon
Options of every mac-cu command: --help (Show this page and do nothing, not after --mode), -h (Show this page and do nothing, not after --mode)

## mac-cu --update (command): Say how to update mac-cu: with GestureHub. It can start GestureHub, it installs nothing, and the exit code is 1
Not in this list. Served by command: mac-cu --update
Example: mac-cu --update
Command: mac-cu --update
Options of every mac-cu command: --help (Show this page and do nothing, not after --mode), -h (Show this page and do nothing, not after --mode)

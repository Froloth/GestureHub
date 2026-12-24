# Changelog

## 2.3.1

Security: In 2.3.0 a share link could give access to the whole Web Hub. The hub now enforces the limits of share links, checks requests to a hub without a token and refuses unsafe input.

What to do:

1. Quit GestureHub and stop every running `gesturectl serve` and MCP process. The 2.3.0 code runs until then.
2. Update GestureHub and any separately installed gesturectl to 2.3.1, then start them again.
3. If you shared a link, change any token you set yourself and issue new links. A link without a device covers all simulators.

A hub without a token now accepts only localhost and 127.0.0.1 as its host name. For another host name, run `gesturectl serve --token <secret>`. In the app, stop the hub, turn on "Allow Local Network (Linux / Windows / LAN)" and start it again; this creates a token.

Fixed a script error that prevented the web console from loading devices and sending input. `gesturectl serve link` now shows the reason when the hub issues no link.

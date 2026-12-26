# Changelog

## 2.3.1

Security: In 2.3.0 a share link could give access to the whole Web Hub. The hub now enforces the limits of share links, checks requests to a hub without a token and refuses unsafe input.

What to do:

1. Stop every running `gesturectl serve` and MCP process, and quit every app that runs the Web Hub. The 2.3.0 code runs until then.
2. Update GestureKit or gesturectl to 2.3.1, then start them again.
3. If you shared a link, change any token you set yourself and issue new links. A link without a device covers all simulators.

A hub without a token now accepts only localhost and 127.0.0.1 as its host name. For another host name, start the hub with a token (`gesturectl serve --token <secret>`).

Fixed a script error that prevented the web console from loading devices and sending input. `gesturectl serve link` now shows the reason when the hub issues no link.

# ViewInspector notices

`Packages/ViewInspector` is a port of the Simulator view hierarchy inspector from the
`mac-pilot` project. The Swift sources under `Sources/ViewInspector` and the capture helper under
`Resources/view-capture` were adapted from that project's `mac-computer-use` skill: types and
identifiers were renamed for GestureHub, the host-application integration was replaced by the
`ViewInspectorHost` protocol, an admission guard (`ViewTargetEligibility`), a process-group watchdog
(`ProcessWatchdog`) and an explicit edit ledger (`ViewEditLedger`) were added, and the resident
helper build step was moved into `Resources/view-capture/build_resident.py`.

## Upstream attribution

| Upstream | Copyright | License |
| --- | --- | --- |
| `mac-pilot` | Copyright (c) 2026 oozoofrog | MIT |
| `mac-pilot` / `mac-computer-use` skill | Copyright (c) 2026 BrickleRex | MIT |

The port keeps both copyright notices. It does not change upstream attribution and grants no
rights beyond the license below.

## MIT License

Copyright (c) 2026 oozoofrog

Copyright (c) 2026 BrickleRex

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

## Compatibility with GestureHub

The GestureHub application is distributed under the GNU General Public License, version 3. The MIT
license is compatible with GPL-3.0: MIT-licensed code can be combined into a GPL-3.0 work as long as
the copyright and permission notices above stay with it. When this package is linked into
GestureHub, the combined application is distributed under GPL-3.0 and this file MUST ship with it.
The package itself remains usable under the MIT terms above.

## Dependencies

This package has no third-party dependencies. It uses Apple frameworks only (Foundation,
CoreFoundation, AppKit, SwiftUI, Metal, MetalKit, QuartzCore, ImageIO, UniformTypeIdentifiers,
Security, simd; the tests also use XCTest and CryptoKit) and, at run time, tools that ship with Xcode
and macOS (`xcrun`, `python3`, `lldb`, `debugserver`, `simctl`, `codesign`, `clang`, `swiftc`).
None of those tools is redistributed here.

# physical

Allow UUID. Release keeps XCTest 24h. xctest_start switches apps, xctest_stop ends it.

Generated from the catalog by `scripts/generate-reference.sh`. Do not edit.

- [list](physical/1.md): List real iPhones, iPads and Apple Watches visible to devicectl
- [allow](physical/1.md): Allow one connected physical device on this connection
- [release](physical/1.md): Clear this connection’s physical device selection
- [screenshot](physical/1.md): Capture a single frame of the allowed iPhone, iPad or Apple Watch, even when locked
- [ocr](physical/1.md): Read the text on the screen of the allowed iPhone, iPad or Apple Watch without a runner, also from games and canvases
- [tap](physical/1.md): Tap or hold one point on the allowed iPhone or Apple Watch
- [swipe](physical/1.md): Swipe between two points on the allowed iPhone or Apple Watch
- [button](physical/1.md): Press or hold a hardware button of the allowed iPhone to change the volume, lock the phone or go home
- [type](physical/1.md): Type US hardware keyboard characters into the focused field on the allowed iPhone
- [sensor_replay](physical/1.md): Stage a sensor timeline for an app on a real device that contains the package SensorReplay
- [xctest_start](physical/1.md): Start or reuse a signed XCTest runner on iPhone, iPad or Apple Watch and select the target app
- [xctest_status](physical/1.md): Poll after xctest_start. Only status moves the session from starting to ready
- [xctest_ping](physical/1.md): Ask an already ready runner of xctest_start to reply. Does not advance startup or check the foreground app
- [xctest_activate](physical/2.md): With a ready runner of xctest_start, bring its app to the front. Starts it if needed. For another app call xctest_start again
- [xctest_describe](physical/2.md): With a ready runner of xctest_start, read an accessibility snapshot of its app: element identifiers, labels and values
- [xctest_wait](physical/2.md): With a ready runner of xctest_start, wait for at least one matching element. found is false at timeout. Does not test hittability
- [xctest_tap](physical/2.md): Tap one enabled, hittable element by identifier or label, or a normalized point in the foreground app with XCTest
- [xctest_swipe](physical/2.md): Swipe between two normalized points in the foreground app with XCTest
- [xctest_type](physical/2.md): With a ready runner of xctest_start, tap one enabled, hittable text field, text view or search field and type at the insertion point. No secure fields. Does not clear existing text
- [xctest_ocr](physical/2.md): With a ready runner of xctest_start, read the text in the picture of its app, also from games and canvases, with the points for xctest_tap
- [xctest_stop](physical/2.md): Stop the shared XCTest runner for this UUID and remove temporary test files. stopped is false without a session. clean is there only with stopped true and reports a normal successful process exit. The physical device stays allowed.
- [apple_tv](physical/2.md): Automate a physical Apple TV box
- [vision_pro](physical/2.md): Control a real Apple Vision Pro headset
- [ipad_touch](physical/2.md): Tap coordinates, swipe, drag, scroll or long press on a real iPad via HID
- [ipad_watch_typing](physical/2.md): Type text directly using raw HID on a real iPad or Apple Watch
- [ipad_watch_buttons](physical/2.md): Press a hardware button such as home, volume, side or the digital crown on a physical iPad or Apple Watch over HID
- [app_control](physical/2.md): Install, terminate, quit or uninstall an app, open a link or URL, read logs, record video, restart or reboot a real device such as an iPhone, iPad or Apple Watch
- [multi_touch](physical/2.md): Pinch, zoom, rotate, double tap or change to landscape on a real iPhone, iPad or Apple Watch
- [unlock](physical/2.md): Unlock a real iPhone, iPad or Apple Watch or enter its passcode
- [device_location](physical/2.md): Fake the GPS location of a real iPhone, iPad or Apple Watch
- [device_settings](physical/2.md): Change dark mode, text size, contrast, VoiceOver, language, status bar or orientation of a real iPhone or iPad
- [device_permissions](physical/2.md): Grant or reset a permission of an app on a real device, or answer its alert
- [device_files](physical/2.md): Copy files, photos or the clipboard to or from a real iPhone, iPad or Apple Watch
- [device_logs](physical/2.md): Read logs, crash reports, network requests, processes or CPU use of a real device, or record its screen as a video
- [device_network](physical/2.md): Record, fake, block or slow down the network requests of an app on a real device
- [device_events](physical/2.md): Simulate Face ID, Touch ID, a shake or a push notification on a real device
- [device_compare](physical/2.md): Compare the screen of a real device with a saved picture, check its accessibility or run a file of steps

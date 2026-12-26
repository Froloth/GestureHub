# app

Apps of a leased simulator: start, install, links, push, permissions, settings, network, scenarios, sensors.

Generated from the catalog by `scripts/generate-reference.sh`. Do not edit.

- [launch](app/1.md): Start an installed app and wait until it is on the screen
- [terminate](app/1.md): Stop an app
- [install](app/1.md): Install an app that was built for the simulator
- [open_url](app/1.md): Open a web address or a deep link
- [location](app/1.md): Set the place that the simulator reports
- [push](app/1.md): Send a push notification to an app on the simulator
- [privacy](app/1.md): Give an app a permission, or take it away
- [status_bar](app/1.md): Fix the status bar at 9:41 with a full battery, for pictures
- [ui_get](app/1.md): Read appearance, text size and contrast of the device
- [ui_appearance](app/1.md): Switch between light and dark mode
- [ui_content_size](app/1.md): Change the text size, Dynamic Type
- [ui_contrast](app/1.md): Switch Increase Contrast on or off
- [photos](app/1.md): Add pictures and videos to the photo library
- [scenario](app/1.md): Run a file of steps and check the screen
- [sensor_replay](app/1.md): Give an app that contains the package SensorReplay a timeline of sensor values: motion, workout, location, microphone, camera
- [net](app/1.md): Record the network requests of an app that this action started again, or fake the answers
- [app_cache](app/2.md): Install an app only when its code changed, or look at the code of an app
- [env](app/2.md): Change appearance, language and region in one call, or reset the keychain
- [fidelity](app/2.md): Read or change the graphics quality of all simulators on this Mac
- [launch_arguments](app/2.md): Start an app with launch arguments or environment variables
- [mock_remove](app/2.md): Remove one network mock
- [net_log_clear](app/2.md): Clear, empty or reset the network request log
- [net_bodies](app/2.md): Read the headers or the body of a network request or response
- [uninstall](app/2.md): Uninstall an app, delete or remove it from the simulator
- [clear_data](app/2.md): Clear the data of an app, such as its files, database and UserDefaults
- [location_clear](app/2.md): Clear or reset the simulated location, so that the device has none
- [list_apps](app/2.md): List the installed apps of a simulator, or read the version or folder of one
- [app_files](app/2.md): Copy files into or out of the container of an app, or read its database and UserDefaults
- [build_test](app/2.md): Build an Xcode project, run unit tests or UI tests, or attach a debugger
- [apple_account](app/2.md): Sign in with an Apple Account, sync iCloud, use the App Store or make a test purchase
- [deny_dialog](app/2.md): Answer all system alerts and permission dialogs by themselves
- [location_route](app/2.md): Move the simulated location along a route, a path or a scenario such as a city run
- [permission_reset](app/2.md): Reset a permission so that the app asks again, or read which permissions it has
- [status_bar_values](app/2.md): Show another time, battery level, carrier or network in the status bar
- [date_time](app/2.md): Change the date, the time, the time zone or the clock of a device or of the Mac
- [throttle](app/2.md): Slow the network down, go offline or switch on airplane mode
- [root_certificate](app/2.md): Install a root certificate, or let a device trust a proxy
- [accessibility_settings](app/2.md): Switch on VoiceOver, bold text, inverted colors, button shapes or another setting for accessibility
- [contacts](app/2.md): Add contacts, calendar events, reminders, health records or messages to a device
- [incoming_call](app/2.md): Receive a phone call, a text message or a FaceTime call on a simulator
- [camera_feed](app/2.md): Give the camera of a simulator a picture or a video, or its microphone a sound
- [memory_warning](app/2.md): Send a memory warning, start a background fetch or suspend an app

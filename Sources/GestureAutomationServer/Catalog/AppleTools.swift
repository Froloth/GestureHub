/// What the Apple tool behind an action can do and the action cannot. Each sentence was compared with the help of the tool
/// in Xcode 27 and with the call in the code. The commands in it work outside GestureHub and check no lease.
enum AppleTools {
    private static let outside = "Outside GestureHub, "

    static let leftOut: [String: String] = [
        "app launch": "arguments, environment variables, waiting for a debugger and a choice of the architecture. "
            + outside + "xcrun simctl launch has them",
        "app install": "a list of the installed apps, the folder of an app and its removal. "
            + outside + "xcrun simctl listapps, get_app_container and uninstall do that",
        "app location": "a route, a moving position, the scenarios of Apple and no position at all. "
            + outside + "xcrun simctl location <udid> start, run, list and clear do that",
        "app push": "messages for VoIP, complications and file providers, which simctl push does not send. It takes at most 4096 bytes "
            + "with the key aps. A push through the servers of Apple needs the server of the app",
        "app privacy": "a reset, after which the app asks again, and reading the present state. " + outside
            + "xcrun simctl privacy <udid> reset <service> <bundle-id> resets. The help of simctl names the services all, calendar, "
            + "contacts-limited, contacts, location, location-always, photos-add, photos, media-library, microphone, motion, reminders "
            + "and siri. It does not name camera, which works here too. notifications is refused",
        "app status_bar": "another time, battery level, carrier or network type. It always shows 9:41, a charged battery of 100, 4 bars and "
            + "Wi-Fi. " + outside + "xcrun simctl status_bar <udid> override takes other values",
        "app photos": "albums, and reading or deleting pictures. simctl addmedia behind it also takes contacts as .vcf files",
        "app ui_content_size": "one step larger or smaller. " + outside + "xcrun simctl ui <udid> content_size increment does that",
        "app ui_contrast": "other settings for accessibility, such as bold text, inverted colors or VoiceOver. app fidelity switches Reduce "
            + "Motion together with the graphics quality",
        "app env": "the date and the clock. A simulator has those of this Mac",
        "app open_url": "the choice of the app that opens the address",
        "inspect screenshot": "a mask of the rounded corners, TIFF, BMP and GIF. " + outside
            + "xcrun simctl io <udid> screenshot has them. Content below the screen needs a scroll and another picture",
        "inspect logs": "lines from before the call, other processes and a predicate of your own. " + outside
            + "xcrun simctl spawn <udid> log show --last 5m reads older lines",
        "inspect profile": "memory, leaks, frame rate, energy and the other templates of Instruments. It uses sample, not xctrace. " + outside
            + "xcrun xctrace record --template Leaks --device <udid> --attach <pid> finds leaks",
        "inspect audit": "color contrast and VoiceOver itself. XCTest has performAccessibilityAudit",
        "gesturectl record": "sound, GIF and a mask of the rounded corners",
        "device boot": "a choice of the architecture and of disabled services. " + outside + "xcrun simctl boot has them",
        "device saved": "a copy as another simulator in one step. " + outside + "xcrun simctl clone <udid> <name> makes one",
        "device caps": "a full report for Apple. " + outside + "xcrun simctl diagnose writes one",
        "library runtimes": "a check, an unmount or the deletion of a runtime. " + outside
            + "xcrun simctl runtime verify, unmount and delete do that",
        "library install_runtime": "Xcode itself and its components. " + outside
            + "xcodebuild -downloadComponent has metaltoolchain and devicesupport",
        "library create_device": "an upgrade of a simulator to a newer runtime. " + outside
            + "xcrun simctl upgrade <udid> <runtime-id> does that",
        "physical list": "the apps, processes, files and lock state of a device. " + outside
            + "xcrun devicectl device info has apps, processes, files and lockState",
        "physical screenshot": "a video. " + outside
            + "xcrun devicectl device capture screenrecording --device <UUID> --destination <file.mp4> --duration <seconds> records one",
        "physical tap": "a second finger, an iPad and a landscape screen",
        "physical swipe": "a path with more than two points, a second finger, an iPad and a landscape screen",
        "physical button": "Siri, the Action button, Camera Control, the crown and every button of an iPad or a Watch",
        "physical type": "shortcuts, and letters outside the US keyboard",
        "physical sensor_replay": "the real sensors of the system. " + outside
            + "xcrun devicectl device simulate location coordinate --device <UUID> --latitude <n> --longitude <n> sets the place for every app",
        "physical xctest_start": "your own test cases. The runner only takes the xctest actions of physical. " + outside
            + "xcodebuild test runs the tests of a project",
        "physical xctest_tap": "a double tap, a long press, a swipe, a pinch and a scroll to the element",
        "physical xctest_swipe": "swiping by element name, multiple fingers and a choice of drag speed",
        "physical xctest_type": "secure fields, single keys and the deletion of the old text",
        "physical xctest_wait": "waiting until an element is gone",
        "webinspector screenshot": "the page below the viewport",
        "webinspector network": "request bodies, blocking, fake answers and slow connections",
        "webinspector eval": "the debugger with breakpoints, the timeline and the storage view of Web Inspector in Safari",
        "webinspector cookies": "setting and deleting cookies"
    ]
}

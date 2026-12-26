import GestureCore
import HubCatalog

/// Settings of the device that an app sees.
extension AppAction {
    static let uiGetEntry = Entry.simulator(
        "app", "ui_get", "Read appearance, text size and contrast of the device", legacy: "get_ui_settings").with { entry in
        entry.keywords += ["dark", "light", "dynamic", "type", "font", "settings", "current"]
        entry.examples = [#"{"action":"ui_get","token":"T"}"#]
        entry.commands = [CommandUse("ui")]
    }

    private static let written = Effect(changes: "the whole device; it stays until the next change",
                                        proves: "the system took it", unproved: "the new value. Read the settings to see it")

    private static let appearance = Parameter("appearance", .choice(["light", "dark"])).with { field in
        field.old = ["mode"]
    }

    static let uiAppearanceEntry = Entry.simulator("app", "ui_appearance", "Switch between light and dark mode", [
        appearance.with { field in
            field.presence = .required
            field.command = [.argument("appearance")]
        }
    ], legacy: "set_appearance").with { entry in
        entry.keywords += ["dark", "light", "theme", "mode", "night"]
        entry.effect = written
        entry.examples = [#"{"action":"ui_appearance","token":"T","appearance":"dark"}"#]
        entry.commands = [CommandUse("ui appearance", example: ["dark"])]
    }

    static let uiContentSizeEntry = Entry.simulator("app", "ui_content_size", "Change the text size, Dynamic Type", [
        Parameter("size", .cases(of: ContentSize.self), "large is the default of the system", required: true).with { field in
            field.command = [.argument("size")]
        }
    ], legacy: "set_content_size").with { entry in
        entry.keywords += ["dynamic", "type", "font", "large", "accessibility", "bigger", "smaller"]
        entry.effect = written
        entry.examples = [#"{"action":"ui_content_size","token":"T","size":"accessibility-large"}"#]
        entry.commands = [CommandUse("ui content-size", example: ["accessibility-large"])]
    }

    static let uiContrastEntry = Entry.simulator("app", "ui_contrast", "Switch Increase Contrast on or off", [
        Parameter("enabled", .boolean, "", required: true).with { field in
            field.command = [.onOff("enabled")]
        }
    ], legacy: "set_increase_contrast").with { entry in
        entry.keywords += ["accessibility", "increase", "colors"]
        entry.effect = written
        entry.examples = [#"{"action":"ui_contrast","token":"T","enabled":true}"#]
        entry.commands = [CommandUse("ui contrast", example: ["on"])]
    }

    static let statusBarEntry = Entry.simulator(
        "app", "status_bar", "Fix the status bar at 9:41 with a full battery, for pictures", [
            Parameter("enabled", .boolean, "false gives the real one back").with { $0.fallback = true }
        ]).with { entry in
        entry.keywords += ["clock", "time", "battery", "signal", "wifi", "clean", "override", "store"]
        entry.effect = Effect(changes: "stays until enabled is false or the simulator restarts", proves: "the system took it", unproved: "the picture")
        entry.examples = [#"{"action":"status_bar","token":"T","enabled":true}"#]
    }

    // MARK: Several settings

    private static func text(_ name: String, _ description: String) -> Parameter {
        Parameter(name, .string, description).with { $0.command = [.option("--\(name)")] }
    }

    private static func placePart(_ field: Parameter, _ other: String) -> Parameter {
        field.with { own in
            own.presence = .optional
            own.lists = [.simulator, .web]
            own.needs = [Rule(other)]
        }
    }

    private static let place = Shape([latitude, longitude].map { $0.with { $0.command = [.argument($0.name)] } })
    private static let permission: Shape = [
        service.with { field in
            field.presence = .required
            field.command = [.argument("service")]
        },
        Simulator.bundleID
    ]

    private static let takeAway =
        #"{"action":"privacy","token":"T","service":"photos","bundle_id":"com.example.app","grant":false}"#

    private static let oldPlaceAndPermission = [
        placePart(latitude, "longitude"),
        placePart(longitude, "latitude"),
        service.with { field in
            field.lists = [.simulator]
            field.needs = ["bundle_id"]
        },
        Parameter("bundle_id", .string).with { field in
            field.lists = [.simulator]
            field.needs = ["service"]
        },
        Parameter("grant", .boolean).with { field in
            field.lists = [.simulator]
            field.needs = ["service"]
            field.refusals = [Refusal(false, on: [.simulator], "env only gives permissions",
                                      nearest: .call(Call("app", takeAway)))]
        }
    ]

    private static let commandPlaceAndPermission = [
        Simulator.onlyCommand(Parameter("location", .object(place), "The place that every app sees")).with { field in
            field.command = [.option("--location")]
            field.separator = ","
        },
        Simulator.onlyCommand(Parameter("grants", .list(of: .object(permission)), "A permission for an app, may repeat")).with { field in
            field.command = [.option("--grant")]
            field.separator = "="
        }
    ]

    static let envEntry = Entry.simulator(
        "app", "env", "Change appearance, language and region in one call, or reset the keychain", Shape([
            appearance.with { field in
                field.ignoresCase = true
                field.command = [.option("--appearance")]
            },
            text("language", "Such as ko-KR, or several with commas"),
            text("locale", "Such as ko_KR"),
            text("timezone", "Such as Asia/Seoul; host is the one of this Mac. Only a setting: apps keep the time zone of this Mac"),
            Parameter("reset_keychain", .boolean, "Deletes all passwords and keys of the simulator").with { field in
                field.fallback = false
                field.old = ["enabled", OldSpelling("resetKeychain", on: [.web])]
                field.refusals = [Refusal(true, on: [.simulator], "resets the keychain, which this list does not do",
                                          nearest: .command(["env", "--keychain-reset"]))]
                field.destroys = true
                field.command = [.flag("--keychain-reset")]
            },
            Parameter("reboot", .boolean, "Restarts the simulator at the end, so that every app sees the change").with { field in
                field.fallback = false
                field.old = ["relaunch", OldSpelling("restart", on: [.web])]
                field.command = [.flag("--restart")]
            }
        ] + oldPlaceAndPermission + commandPlaceAndPermission)).with { entry in
        entry.lists.insert(.web)
        entry.old = [OldName("env", on: [.web], takes: ["appearance", "language", "locale", "timezone", "latitude", "longitude",
                                                        "reset_keychain", "reboot"])]
        entry.keywords += ["environment", "language", "locale", "region", "keychain", "reset", "korean",
                          "translation", "localization"]
        entry.effect = Effect(changes: "settings of the whole device. An app reads language and region when it starts",
                              destroys: "a reset of the keychain deletes all passwords and keys of the simulator",
                              proves: "applied names the settings that were written")
        entry.examples = [#"{"action":"env","token":"T","language":"ko-KR","locale":"ko_KR"}"#]
        entry.commands = [CommandUse("env", example: ["--language", "ko-KR", "--grant", "photos=com.example.app"])]
    }

    static let fidelityEntry = Entry.simulator(
        "app", "fidelity", "Read or change the graphics quality of all simulators on this Mac", [
            Parameter("graphics", .choice([
                Choice("fast", "Low quality and Reduce Motion on"), Choice("high", "Normal quality and Reduce Motion off")
            ]), "Without it the call reads the quality on this Mac, not Reduce Motion of this device").with { field in
                field.old = ["mode", OldSpelling("mode", on: [.web])]
                field.ignoresCase = true
                field.command = [.argument("graphics")]
            }
        ]).with { entry in
        entry.lists.insert(.web)
        entry.old = [OldName("fidelity", on: [.web], takes: ["graphics"])]
        entry.keywords += ["graphics", "quality", "motion", "animation", "slow", "speed", "reduce"]
        entry.effect = Effect(changes: "the quality is a setting of Simulator for every device on this Mac; "
            + "only Reduce Motion belongs to this device")
        entry.examples = [#"{"action":"fidelity","token":"T"}"#, #"{"action":"fidelity","token":"T","graphics":"fast"}"#]
        entry.commands = [CommandUse("fidelity", example: ["fast"])]
    }
}

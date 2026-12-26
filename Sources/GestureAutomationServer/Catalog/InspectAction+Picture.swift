import HubCatalog

/// Pictures of the screen.
extension InspectAction {
    /// What a picture of both screens does not use.
    private static let single = [Rule("dual", is: true)]

    private static let screenshotShape: Shape = [
        Parameter("format", .choice(["jpeg", "png"])).with { field in
            field.fallback = "jpeg"
            field.excludes = single
            field.lists = Simulator.mcp
        },
        Parameter("max_size", .integer(SimulatorLimits.imageSide), "Longer side, at most. Without it the size in points").with { field in
            field.unit = "pixels"
            field.fallbacks = [.legacy: .integer(SimulatorLimits.legacyImageSide)]
            field.excludes = single
        },
        Parameter("quality", .number(0...1), "Of a JPEG").with { field in
            field.old = [OldSpelling("quality", on: [.new], type: .number(SimulatorLimits.leastJPEGQuality...1))]
            field.fallback = .number(SimulatorLimits.jpegQuality)
            field.needs = [Rule("format", is: "jpeg")]
            field.excludes = single
            field.lists = Simulator.mcp
        },
        Parameter("guides", .boolean, "Draws numbered boxes around the elements of inspect describe").with { field in
            field.fallback = false
            field.excludes = [Rule("dual", is: true, when: true)]
            field.lists = Simulator.mcp
        },
        Parameter("grid_step", .number(0...SimulatorLimits.open, not: [0]), "Draws a grid with this distance").with { field in
            let least: ValueType = .number(SimulatorLimits.leastGridStep...SimulatorLimits.open)
            field.old = [OldSpelling("grid_step", on: [.new], type: least).saying(field.description, unit: "points")]
            field.notes = Dictionary(uniqueKeysWithValues: Simulator.mcp.map { list in
                (list, "More than \(SimulatorLimits.gridLines) lines on one axis: \(list == .new ? "an error" : "the distance is widened")")
            })
            field.unit = "points"
            field.needs = [Rule("guides", is: true)]
            field.lists = Simulator.mcp
        },
        Parameter("dual", .boolean, "Both screens of a foldable: moves the hinge to 0 and then to 180 degrees").with { field in
            field.fallback = false
            field.needs = [Rule("path", when: true)]
            field.lists = [.new, .simulator, .command]
            field.command = [.flag("--dual", saying: "both screens of a foldable: moves the hinge to 0 and then to 180 degrees, "
                + "and writes <file>-folded and <file>-unfolded, always PNG")]
        },
        Parameter("path", .string, "Two files are written beside it, <name>-folded and <name>-unfolded with its extension. Both "
            + "are PNG, so use .png; replaces existing files").with { field in
            field.needs = [Rule("dual", is: true)]
            field.lists = Simulator.mcp
        },
        Parameter("settle_seconds", .number(SimulatorLimits.leastDualSettle...SimulatorLimits.longestInputDuration),
                  "Wait after each fold").with { field in
            field.unit = "seconds"
            field.fallback = .number(SimulatorLimits.dualSettle)
            field.old = ["seconds"]
            field.needs = [Rule("dual", is: true)]
            field.lists = [.new, .simulator, .command]
            field.command = [.option("--settle")]
        },
        Simulator.onlyCommand(Parameter("file", .string, "A name with .jpg or .jpeg gives a JPEG in points, any other a PNG in "
            + "pixels; replaces an existing file", required: true)).with { field in
            field.command = [.argument("file"), .option("--out")]
        }
    ]

    static let screenshotEntry = Entry.simulator("inspect", "screenshot", "Take a picture of the screen", screenshotShape,
                                                 legacy: "screenshot").with { entry in
        entry.keywords += ["capture", "image", "picture", "photo", "see", "look", "grid", "foldable", "both", "screens"]
        entry.effect = Effect(changes: "a picture of both screens moves the hinge, and the device can stay open",
                              proves: "what the screen showed at that moment")
        entry.notes = [.new: "With dual the result has hinge_degrees and its source: motion is a reading, last_command the last position that was sent"]
        entry.examples = [
            #"{"action":"screenshot","token":"T"}"#,
            #"{"action":"screenshot","token":"T","guides":true,"grid_step":50}"#,
            #"{"action":"screenshot","token":"T","dual":true,"path":"/tmp/fold.png"}"#
        ]
        entry.commands = [CommandUse("screenshot", example: ["/tmp/screen.png"])]
    }

    static let compareEntry = Entry.simulator("inspect", "compare", "Compare the screen with a saved picture", [
        Parameter("baseline_path", .string, "The saved picture, a PNG", required: true).with { field in
            field.old = ["path"]
            field.command = [.option("--baseline"), .argument("baseline")]
        },
        Parameter("tolerance", .number(0...1), "Part of the pixels that may differ").with { field in
            field.unit = "0 to 1"
            field.fallback = .number(SimulatorLimits.compareTolerance)
            field.command = [.option("--tolerance")]
        },
        Parameter("record_baseline", .boolean, "Saves the screen as the baseline when the file does not exist, and passes. "
            + "An existing one stays").with { field in
            field.fallback = false
            field.old = ["full"]
            field.command = [.flag("--record-missing", saying: "saves the screen as the baseline when the file does not exist, "
                + "and passes. An existing one stays")]
        },
        Simulator.onlyCommand(Parameter("threshold", .integer(0...255), "Smallest difference of a color value that counts"))
            .with { field in
                field.fallback = .integer(SimulatorLimits.compareThreshold)
                field.command = [.option("--threshold")]
            },
        Simulator.onlyCommand(Parameter("diff_path", .string, "Writes a PNG of the differences; replaces an existing file")).with { field in
            field.command = [.option("--diff"), .option("--out")]
        }
    ]).with { entry in
        entry.keywords += ["regression", "visual", "diff", "snapshot", "baseline", "pixel", "same", "changed"]
        entry.effect = Effect(proves: "the part of the pixels that differ")
        entry.notes = Dictionary(uniqueKeysWithValues: Simulator.mcp.map { ($0, "No picture of the differences on MCP") })
        entry.limits = [
            Limit("ignored at the top, for the status bar", SimulatorLimits.compareIgnoredTop, "% of the height"),
            Limit("width of the compared picture", SimulatorLimits.compareWidth, "px"),
            Limit("difference of a color value that counts", SimulatorLimits.compareThreshold)
        ]
        entry.errors = [Failure("no_baseline", "the file does not exist", cure: "Give record_baseline true once")]
        entry.examples = [#"{"action":"compare","token":"T","baseline_path":"/tmp/home.png","record_baseline":true}"#]
        entry.commands = [CommandUse("compare", example: ["--baseline", "/tmp/home.png", "--diff", "/tmp/diff.png"])]
    }
}

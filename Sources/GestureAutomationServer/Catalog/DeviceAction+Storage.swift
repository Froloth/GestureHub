import HubCatalog

extension DeviceAction {
    private static let snapshot = DeviceEntries.argument("snapshot", "Saved copy name, not the device. Use letters, digits, hyphen, "
        + "underscore or dot. Empty names, . and .. are refused").with {
        $0.old = [.init("name", on: [.simulator, .web])]
        let old = "Letters, digits, . _ and - stay. Each other character becomes _. So a b and a_b are the same copy. "
            + "The result shows the name used."
        $0.notes = [.new: "Any other character is refused.", .simulator: old, .command: old, .web: old]
    }

    private static func overwrite(_ target: String) -> Parameter {
        DeviceEntries.flag("overwrite", "Replace \(target), destroying the previous contents", "--replace").with {
            $0.destroys = true
            $0.old = [.init("replace", on: [.web])]
            $0.corrections = ["replace"]
        }
    }

    private static let save = Variant("save", "Copy simulator data to the Mac. If running, it shuts down first and boots again "
        + "after copying. Apps end. Failure, cancellation or disconnect can leave it off. Replacement keeps the old copy until the new data and metadata are complete", [
            snapshot, Simulator.token, DeviceEntries.takeover,
            overwrite("an existing snapshot").with {
                $0.old.append(.init("create", on: [.simulator]))
            }
        ]).with {
            $0.needs = [.lease, .state("an unprotected simulator in the default device set")]
            $0.notes = [.new: "A running simulator is started again afterwards. When the others fill the boot budget, its save is refused "
                            + "before anything changes. One that is off needs no room.",
                        .command: DeviceEntries.named + " " + DeviceEntries.leaseNote,
                        .simulator: "create:true allows replacement. Without it an existing snapshot is refused."]
            $0.keywords = ["backup", "checkpoint", "clone", "overwrite", "replace"]
        }

    private static let restore = Variant("restore", "Copy saved data into a simulator. Without a destination creates a new device "
        + "of the saved model and runtime. Replacing an existing device stops it and ends its apps. The model and runtime must match. "
        + "Restore erases old data only after copying finishes. A failed restore onto a new simulator can leave that simulator behind", [
            snapshot,
            DeviceEntries.argument("to_udid", "Destination", required: false).with {
                $0.old = [.init("udid", on: [.simulator]), .init("to", on: [.simulator]), .init("target", on: [.web])]
                $0.notes = [.new: "Existing simulator UDID. Requires overwrite:true.",
                            .simulator: "Existing UDID or device name, or a name for a new simulator. Replacement needs overwrite:true.",
                            .command: "Existing UDID or name, or a new name. May also use --udid. Replacement needs --replace."]
                $0.needs = [Rule("overwrite", is: true, on: [.new])]
            },
            overwrite("the existing destination").with { $0.needs = [Rule("to_udid", when: true, on: [.new])] },
            DeviceEntries.boot.with { $0.description = "Start the restored device. Otherwise it stays off" }, DeviceEntries.takeover
        ]).with {
            $0.needs = [.state("the saved runtime and model for a new device, or an unprotected destination you may operate")]
            let made = " Without a destination each call makes a new simulator. You hold no lease on a new simulator. Call device acquire with the udid of the result."
            $0.notes = [.new: "Another caller's lease blocks restore. A boot counts against the budget." + made,
                        .simulator: "Another caller's lease blocks restore. Do not send token." + made,
                        .command: "The destination is the second argument or --udid. Neither --lease nor GESTUREHUB_LEASE "
                            + "nor GESTUREHUB_UDID chooses it. Without a destination a new simulator <name>-restored is made. "
                            + "You hold no lease on it. Use lease acquire with the returned UDID. "
                            + "To replace a simulator that you lease, give its token with --lease or GESTUREHUB_LEASE. "
                            + "Without the token your own lease blocks the command. It waits up to --wait seconds and is then refused. "
                            + DeviceEntries.noBudget]
            $0.keywords = ["rollback", "revert", "recover", "overwrite", "replace"]
        }

    static let savedEntry = Entry("device", "saved", "Manage named simulator data snapshots on this Mac",
                                  Shape(by: .selector("op", default: "list"), [
                                    Variant("list", "List snapshots with readable metadata, newest first. Unfinished operations from ended processes and unrecognized temporary folders appear separately", [
                                        Simulator.onlyCommand(DeviceEntries.flag("sizes", "Include logical data sizes in MiB", "--sizes"))
                                    ]).with {
                                        $0.notes = [.new: "Includes logical data sizes in MiB.",
                                                    .simulator: "Includes logical data sizes in MiB."]
                                    },
                                    save, restore, Variant("delete", "Permanently remove the named snapshot from the Mac", [snapshot])
                                  ])).with {
        operations(&$0, ["list", "save", "restore", "delete"])
        $0.keywords = ["snapshot", "state", "copy"]
        $0.effect = Effect(changes: "All agents on this Mac share the copies. Nobody owns one. Replacement and deletion "
            + "can remove another agent's copy. Choose a name that others do not use.",
                           unproved: "that a copy can run or that the copy saved disk space. A full copy can replace APFS cloning.")
        $0.examples = [
            #"{"action":"saved","op":"list"}"#,
            #"{"action":"saved","op":"save","snapshot":"Clean","token":"T"}"#,
            #"{"action":"saved","op":"restore","snapshot":"Clean"}"#,
            #"{"action":"saved","op":"delete","snapshot":"Clean"}"#
        ]
        $0.commands = [CommandUse("saved", preset: ["op": "list"], takes: []), use("saved list", "list", ["--sizes"]),
                       use("saved save", "save", ["Clean", "--udid", "U"]), use("saved restore", "restore", ["Clean"]),
                       use("saved delete", "delete", ["Clean"])]
    }

    private static let up = Variant("up", "Prepare matching pool devices. Create missing devices using an existing model and "
        + "runtime, boot them and try to pause idle ones. Never shrinks the pool. No matching model is an error. A failure can leave newly created simulators in the pool.", [
            Parameter("pool_size", .integer(1...8), "Total matching devices wanted, including existing and leased ones", required: false).with {
                $0.command = [.argument("pool_size")]
                $0.old = [.init("count", on: [.simulator, .web])]
                $0.fallback = 1
            }
        ] + DeviceEntries.filters.map { field in
            field.name == "family" ? field.with { $0.fallback = "iPhone" } : field
        }).with {
            $0.keywords = ["prewarm", "warm", "size", "total", "add", "capacity", "budget"]
            $0.notes[.command] = DeviceEntries.noBudget
            $0.notes[.new] = "Each boot counts against the boot budget."
        }

    private static let down = Variant("down", "Shut down unprotected pool simulators and end their apps. Another agent's lease "
        + "blocks the operation. Your own leases on pool members end. Without explicit deletion the devices and data remain", [
            DeviceEntries.flag("delete", "After shutdown permanently delete these simulators with their apps and data", "--delete").with {
                $0.destroys = true
                $0.old = [.init("create", on: [.simulator]).saying("Only false is accepted. To delete use gesturectl pool down --delete")]
                $0.refusals = [Refusal(true, on: [.simulator], "create cannot authorize deletion",
                                       nearest: .command(["pool", "down", "--delete"]))]
            },
            DeviceEntries.takeover
        ]).with {
            $0.keywords = ["destroy", "stop", "remove", "delete", "leased", "force"]
            $0.notes[.command] = "This acts on the whole pool and takes no --udid. --force alone never deletes. The pool includes simulators made by lease acquire --create."
            $0.notes[.new] = "The pool includes simulators other agents made with device acquire and create."
            $0.notes[.simulator] = $0.notes[.new]
        }

    static let poolEntry = Entry("device", "pool", "Manage the pool of warm simulators that GestureHub made and that all agents share", Shape(
        by: .selector("op", default: "status"), [
            Variant("status", "List members, holders and boot and freeze state. Idle warm counts booted members without a lease, "
                + "even if not frozen"), up, down
        ])).with {
        operations(&$0, ["status", "up", "down"])
        for list in Simulator.mcp { $0.notes[list] = "To use one, call device acquire." }
        $0.examples = [
            #"{"action":"pool","op":"status"}"#,
            #"{"action":"pool","op":"up","pool_size":2}"#,
            #"{"action":"pool","op":"down"}"#
        ]
        $0.commands = [use("pool", "status"), use("pool status", "status"),
                       use("pool up", "up", ["2"]), use("pool down", "down")]
    }

    private static func use(_ words: String, _ op: Constant, _ example: [String] = []) -> CommandUse {
        CommandUse(words, example: example, preset: ["op": op])
    }

    private static func operations(_ entry: inout Entry, _ operations: [String]) {
        entry.lists = [.new, .simulator, .web]
        entry.old = [OldName("device", entry.action, on: [.simulator])]
        for op in operations {
            let alias = entry.action + "_" + op
            entry.old.append(OldName("device", alias, on: [.simulator], preset: ["op": .string(op)]))
            entry.old.append(OldName(alias, on: [.web], preset: ["op": .string(op)]))
        }
    }
}

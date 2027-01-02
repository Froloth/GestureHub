// swift-tools-version:6.2
import PackageDescription

let strict: [SwiftSetting] = [
    .swiftLanguageMode(.v6),
    .treatAllWarnings(as: .error),
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("InternalImportsByDefault"),
    .enableUpcomingFeature("MemberImportVisibility"),
]

let swiftailSettings: [SwiftSetting] = [.swiftLanguageMode(.v6), .treatAllWarnings(as: .error)]

/// A target of the imported engine, in its default folder, with the strict settings.
func engineTarget(_ name: String, _ dependencies: [Target.Dependency] = []) -> Target {
    .target(name: name, dependencies: dependencies, swiftSettings: strict)
}
func engineTests(_ name: String, _ dependencies: [Target.Dependency]) -> Target {
    .testTarget(name: name, dependencies: dependencies, swiftSettings: strict)
}

let package = Package(
    name: "GestureHub",
    platforms: [.macOS(.v26), .iOS(.v18)],
    products: [
        .executable(name: "GestureHub", targets: ["GestureHub"]),
        .library(name: "GestureCore", targets: ["GestureCore"]),
        .library(name: "SimBridge", targets: ["SimBridge"]),
        .library(name: "SimulatorEngine", targets: ["SimulatorEngine"]),
        .library(name: "PhysicalDeviceKit", targets: ["PhysicalDeviceKit"]),
        .library(name: "WebInspectorKit", targets: ["WebInspectorKit"]),
        .library(name: "SimulatorCoordination", targets: ["SimulatorCoordination"]),
        .library(name: "SimulatorTurbo", targets: ["SimulatorTurbo"]),
        .library(name: "GestureAutomationServer", targets: ["GestureAutomationServer"]),
        .library(name: "GestureKit", targets: ["GestureKit"]),
        .executable(name: "gesturectl", targets: ["gesturectl"]),
        .library(name: "ViewInspector", targets: ["ViewInspector"]),
        .library(name: "SimulatorStageUI", targets: ["SimulatorStageUI"]),
        .library(name: "GestureStageKit", targets: ["GestureStageKit"]),
        .executable(name: "browserctl", targets: ["browserctl"]),
        .library(name: "BrowserKit", targets: ["BrowserKit"]),
        .library(name: "ABRemote", targets: ["ABRemote"]),
        .library(name: "TerminalUI", targets: ["TerminalUI"]),
        .library(name: "TerminalDriver", targets: ["TerminalDriver"]),
        .library(name: "SwiftailCrypto", targets: ["SwiftailCrypto"]),
        .library(name: "SwiftailBase", targets: ["SwiftailBase"]),
        .library(name: "SwiftailWireGuard", targets: ["SwiftailWireGuard"]),
        .library(name: "SwiftailHTTP2", targets: ["SwiftailHTTP2"]),
        .library(name: "SwiftailControl", targets: ["SwiftailControl"]),
        .library(name: "SwiftailDERP", targets: ["SwiftailDERP"]),
        .library(name: "SwiftailMagicsock", targets: ["SwiftailMagicsock"]),
        .library(name: "SwiftailEngine", targets: ["SwiftailEngine"]),
        .library(name: "Swiftail", targets: ["Swiftail"]),
    ],
    dependencies: [],
    targets: [
        .executableTarget(
            name: "GestureHub",
            dependencies: ["GestureKit", "SimBridge", "GestureStageKit", "SimulatorStageUI", "ViewInspector", "HubServer", "SimulatorPanel", "MacPanel", "BrowserPanel", "ABPortal"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "GestureHubTests", dependencies: ["GestureHub", "GestureKit", "SimulatorPanel", "MacPanel", "BrowserPanel"], swiftSettings: [.swiftLanguageMode(.v5)]),

        // Simulator and inspector
        .target(
            name: "SimBridge",
            path: "Sources/SimBridge",
            linkerSettings: [
                .linkedFramework("Foundation"),
                .linkedFramework("AppKit"),
                .linkedFramework("IOSurface"),
            ]
        ),
        .target(
            name: "GestureCore",
            path: "Sources/GestureCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "PhysicalDeviceKit",
            dependencies: ["GestureCore"],
            path: "Sources/PhysicalDeviceKit",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "WebInspectorKit",
            dependencies: ["GestureCore"],
            path: "Sources/WebInspectorKit",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "SimulatorEngine",
            dependencies: ["GestureCore", "SimBridge"],
            path: "Sources/SimulatorEngine",
            resources: [.copy("Resources/SimHelper")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "SimulatorCoordination",
            dependencies: ["GestureCore", "SimBridge", "SimulatorEngine", "HubCore"],
            path: "Sources/SimulatorCoordination",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "SimulatorTurbo",
            dependencies: ["GestureCore", "SimBridge", "SimulatorEngine", "SimulatorCoordination"],
            path: "Sources/SimulatorTurbo",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "GestureAutomationServer",
            dependencies: [
                "HubCore",
                "HubCatalog",
                "GestureCore",
                "SimBridge",
                "SimulatorEngine",
                "SimulatorCoordination",
                "SimulatorTurbo",
                "PhysicalDeviceKit",
                "WebInspectorKit",
            ],
            path: "Sources/GestureAutomationServer",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "GestureKit",
            dependencies: [
                "GestureCore",
                "SimBridge",
                "SimulatorEngine",
                "PhysicalDeviceKit",
                "WebInspectorKit",
                "SimulatorCoordination",
                "SimulatorTurbo",
                "GestureAutomationServer",
            ],
            path: "Sources/GestureKit",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "gesturectl",
            dependencies: ["GestureKit", "SimBridge", "HubIPC", "HubMCP", "HubList", "HubCore", "HubCatalog", "MacControl",
                           "BrowserKit", "AutomatedChromeCLI", "HubRemote", "ABPortal", "ABClient", "ABSystem", "ABCore"],
            path: "Sources/gesturectl",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "lease-probe",
            dependencies: ["GestureAutomationServer", "SimulatorCoordination", "HubCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "GestureKitTests",
            dependencies: [
                "lease-probe",
                "GestureCore",
                "SimBridge",
                "SimulatorEngine",
                "PhysicalDeviceKit",
                "WebInspectorKit",
                "SimulatorCoordination",
                "SimulatorTurbo",
                "GestureAutomationServer",
                "GestureKit",
            ],
            path: "Tests/GestureKitTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "ViewInspector",
            path: "Sources/ViewInspector",
            // Copied verbatim as one directory: capture.py locates its siblings by relative path.
            resources: [.copy("Resources/view-capture")],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
                .linkedFramework("Security"),
            ]
        ),
        .testTarget(
            name: "ViewInspectorTests",
            dependencies: ["ViewInspector"],
            path: "Tests/ViewInspectorTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "SimulatorStageUI",
            dependencies: [
                "ViewInspector",
                "GestureKit",
            ],
            path: "Sources/SimulatorStageUI",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("SceneKit"),
                .linkedFramework("Metal"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("CoreImage"),
                .linkedFramework("IOSurface"),
            ]
        ),
        .target(
            name: "GestureStageKit",
            dependencies: ["SimulatorStageUI", "ViewInspector"],
            path: "Sources/GestureStageKit",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "SimulatorStageUITests",
            dependencies: ["GestureKit", "GestureStageKit", "SimBridge", "SimulatorStageUI", "ViewInspector"],
            path: "Tests/SimulatorStageUITests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),

        // The standalone build still compiles main.swift and these same sources.
        .target(
            name: "MacControl",
            dependencies: ["HubCore", "HubInput", "HubIPC", "HubApproval", "HubCatalog"],
            path: "MacPilot/mac-computer-use/skills/mac-computer-use/scripts/mac-cu-src",
            exclude: [
                "main.swift", "CoordinationQueue.swift", "CoordinationTypes.swift", "PermissionGate.swift",
                "InputSafety.swift", "KeyboardLayout.swift",
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),

        // Terminal and mobile transport
        // Pure SwiftUI-faithful declarative graph, layout, shaping, diff encoding, and background actors.
        .target(name: "TerminalUI", swiftSettings: strict),
        // POSIX raw terminal, input sequence parser, PTY host, and DECSET frame writer.
        .target(name: "TerminalDriver", dependencies: ["TerminalUI"], swiftSettings: strict),

        .testTarget(name: "TerminalUITests", dependencies: ["TerminalUI"], swiftSettings: strict),
        .testTarget(name: "TerminalDriverTests", dependencies: ["TerminalUI", "TerminalDriver"], swiftSettings: strict),
        .target(name: "SwiftailCrypto", swiftSettings: swiftailSettings),
        .testTarget(
            name: "SwiftailCryptoTests",
            dependencies: ["SwiftailCrypto"],
            resources: [.copy("Vectors")],
            swiftSettings: swiftailSettings
        ),
        .target(name: "SwiftailBase", swiftSettings: swiftailSettings),
        .testTarget(name: "SwiftailBaseTests", dependencies: ["SwiftailBase"], swiftSettings: swiftailSettings),
        .target(name: "SwiftailWireGuard", dependencies: ["SwiftailBase", "SwiftailCrypto"], swiftSettings: swiftailSettings),
        .testTarget(name: "SwiftailWireGuardTests", dependencies: ["SwiftailWireGuard", "SwiftailBase", "SwiftailCrypto"], swiftSettings: swiftailSettings),
        .testTarget(name: "SwiftailWireGuardInteropTests", dependencies: ["SwiftailWireGuard", "SwiftailBase"], swiftSettings: swiftailSettings),
        .target(name: "SwiftailHTTP2", swiftSettings: swiftailSettings),
        .testTarget(name: "SwiftailHTTP2Tests", dependencies: ["SwiftailHTTP2"], resources: [.copy("Fixtures")], swiftSettings: swiftailSettings),
        .testTarget(name: "SwiftailHTTP2InteropTests", dependencies: ["SwiftailHTTP2"], swiftSettings: swiftailSettings),
        .target(name: "SwiftailTKA", dependencies: ["SwiftailBase", "SwiftailCrypto"], swiftSettings: swiftailSettings),
        .testTarget(
            name: "SwiftailTKATests",
            dependencies: ["SwiftailTKA", "SwiftailBase", "SwiftailCrypto"],
            resources: [.copy("Fixtures")],
            swiftSettings: swiftailSettings
        ),
        .target(name: "SwiftailControl", dependencies: ["SwiftailBase", "SwiftailCrypto", "SwiftailHTTP2", "SwiftailIO", "SwiftailTKA"], swiftSettings: swiftailSettings),
        .testTarget(name: "SwiftailControlInteropTests", dependencies: ["SwiftailControl", "SwiftailBase"], swiftSettings: swiftailSettings),
        .testTarget(
            name: "SwiftailControlTests",
            dependencies: ["SwiftailControl", "SwiftailBase", "SwiftailCrypto", "SwiftailHTTP2", "SwiftailTKA"],
            resources: [.copy("Fixtures")],
            swiftSettings: swiftailSettings
        ),
        .target(name: "SwiftailIO", dependencies: ["SwiftailBase"], swiftSettings: swiftailSettings),
        .testTarget(name: "SwiftailIOTests", dependencies: ["SwiftailIO"], swiftSettings: swiftailSettings),
        .target(name: "SwiftailMagicsock", dependencies: ["SwiftailBase", "SwiftailCrypto"], swiftSettings: swiftailSettings),
        .testTarget(
            name: "SwiftailMagicsockTests",
            dependencies: ["SwiftailMagicsock", "SwiftailBase", "SwiftailCrypto"],
            resources: [.copy("Fixtures")],
            swiftSettings: swiftailSettings
        ),
        .target(name: "SwiftailDERP", dependencies: ["SwiftailBase", "SwiftailCrypto", "SwiftailIO"], swiftSettings: swiftailSettings),
        .testTarget(name: "SwiftailDERPTests", dependencies: ["SwiftailDERP", "SwiftailBase", "SwiftailCrypto", "SwiftailIO"], swiftSettings: swiftailSettings),
        .testTarget(name: "SwiftailDERPInteropTests", dependencies: ["SwiftailDERP", "SwiftailBase", "SwiftailIO"], swiftSettings: swiftailSettings),
        .target(name: "SwiftailEngine", dependencies: ["SwiftailBase", "SwiftailWireGuard", "SwiftailControl"], swiftSettings: swiftailSettings),
        .testTarget(
            name: "SwiftailEngineTests",
            dependencies: ["SwiftailEngine", "SwiftailBase", "SwiftailWireGuard", "SwiftailControl"],
            resources: [.copy("Fixtures")],
            swiftSettings: swiftailSettings
        ),
        .target(name: "SwiftailNetstack", dependencies: ["SwiftailBase"], swiftSettings: swiftailSettings),
        .testTarget(
            name: "SwiftailNetstackTests",
            dependencies: ["SwiftailNetstack", "SwiftailBase"],
            resources: [.copy("Fixtures")],
            swiftSettings: swiftailSettings
        ),
        .target(name: "Swiftail", dependencies: ["SwiftailBase", "SwiftailEngine", "SwiftailControl", "SwiftailDERP", "SwiftailIO", "SwiftailMagicsock", "SwiftailNetstack"], swiftSettings: swiftailSettings),
        .testTarget(name: "SwiftailTests", dependencies: ["Swiftail", "SwiftailBase", "SwiftailControl", "SwiftailDERP", "SwiftailMagicsock"], swiftSettings: swiftailSettings),
        .testTarget(
            name: "SwiftailInteropTests",
            dependencies: ["Swiftail", "SwiftailBase", "SwiftailControl", "SwiftailMagicsock", "SwiftailCertificates", "SwiftailLoopback", "SwiftailPairing"],
            swiftSettings: swiftailSettings
        ),
        .target(name: "SwiftailCertificates", dependencies: ["Swiftail", "SwiftailBase", "SwiftailControl", "SwiftailIO"], swiftSettings: swiftailSettings),
        .testTarget(
            name: "SwiftailCertificatesTests",
            dependencies: ["SwiftailCertificates", "Swiftail", "SwiftailBase"],
            resources: [.copy("Fixtures")],
            swiftSettings: swiftailSettings
        ),
        .target(name: "SwiftailLoopback", dependencies: ["Swiftail", "SwiftailBase", "SwiftailCrypto", "SwiftailIO"], swiftSettings: swiftailSettings),
        .testTarget(name: "SwiftailLoopbackTests", dependencies: ["SwiftailLoopback", "Swiftail", "SwiftailBase", "SwiftailIO", "SwiftailControl", "SwiftailEngine"], swiftSettings: swiftailSettings),
        .target(name: "SwiftailPairing", dependencies: ["Swiftail", "SwiftailBase", "SwiftailCrypto", "SwiftailIO"], swiftSettings: swiftailSettings),
        .testTarget(
            name: "SwiftailPairingTests",
            dependencies: ["SwiftailPairing", "Swiftail", "SwiftailBase", "SwiftailControl", "SwiftailEngine"],
            resources: [.copy("Fixtures")],
            swiftSettings: swiftailSettings
        ),


        // Browser
        // Mobile wire types. Foundation and CryptoKit only, no package dependencies.
        .target(name: "ABRemote", swiftSettings: strict),
        .testTarget(name: "ABRemoteTests", dependencies: ["ABRemote"], swiftSettings: strict),

        .target(
            name: "BrowserKit",
            dependencies: ["HubCore", "HubInput", "HubIPC", "ABCore", "HubCatalog"],
            path: "Sources/BrowserKit",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "MenuDesign",
            path: "docs/menu-design/.design-env/generated/apple",
            exclude: ["Assets.xcassets"],
            swiftSettings: [.swiftLanguageMode(.v6), .treatAllWarnings(as: .error)]
        ),
        engineTarget("BrowserHub", ["BrowserKit", "MenuDesign"]),
        engineTests("BrowserHubTests", ["BrowserHub", "BrowserKit"]),
        .executableTarget(
            name: "browserctl",
            dependencies: [
                "BrowserKit", "BrowserHub", "HubDaemon", "HubRemote", "AutomatedChromeCLI", "ABPortal", "ABSystem",
            ],
            path: "Sources/browserctl",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "HubDaemon",
            dependencies: ["BrowserKit", "ABCore", "ABProtocol", "ABReader", "ABChromium", "ABDaemon", "ABSystem", "ABWebKit", "HubIPC", "HubCore", "HubCatalog"],
            path: "Sources/HubDaemon",
            swiftSettings: strict
        ),
        // `browserctl remote`: the paired phone's bridge to the daemon's sessions, with RemoteSudo approval. Swiftail
        // carries it over the tailnet from any network without the system Tailscale app.
        engineTarget(
            "HubRemote",
            ["ABRemote", "ABClient", "ABCore", "ABProtocol", "ABSystem", "Swiftail", "SwiftailBase", "HubApproval"]),
        .testTarget(
            name: "HubRemoteTests",
            dependencies: ["HubRemote", "ABRemote", "ABCore", "ABProtocol"],
            path: "Tests/HubRemoteTests",
            exclude: ["Fixtures"],
            swiftSettings: strict
        ),
        .testTarget(
            name: "BrowserKitTests",
            dependencies: ["BrowserKit"],
            path: "Tests/BrowserKitTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "HubDaemonTests",
            dependencies: ["BrowserKit", "HubDaemon", "ABCore", "ABProtocol", "ABReader", "ABChromium", "ABDaemon", "ABSystem", "ABWebKit"],
            path: "Tests/HubDaemonTests",
            swiftSettings: strict
        ),

        // The automated Chrome engine. Pure value types first, then the boundary modules.
        engineTarget("ABCore"),
        engineTarget("ABProtocol", ["ABCore"]),
        engineTarget("ABReader", ["ABCore", "ABProtocol"]),
        engineTarget("ABTUI", ["ABCore", "ABProtocol", "ABReader", "TerminalUI"]),
        engineTarget("ABSystem", ["ABCore"]),
        // The WebKit backend of the agent browser plan (AB-02/04): WKWebView on the daemon's main thread.
        engineTarget("ABWebKit", ["ABCore", "BrowserKit", "HubCatalog"]),
        engineTarget("ABCDP", ["ABCore", "HubIPC"]),
        engineTarget("ABChromium", ["ABCore", "ABCDP", "ABSystem", "HubIPC"]),
        engineTarget("ABDaemon", ["ABCore", "ABProtocol", "ABReader", "ABSystem", "HubIPC", "ABChromium"]),
        engineTarget("ABClient", ["ABCore", "ABProtocol", "ABSystem", "HubIPC", "BrowserKit"]),
        engineTarget("ABPortal", ["ABClient", "ABCore", "ABProtocol", "ABSystem", "HubCore", "HubIPC", "HubMCP"]),
        // The automated Chrome commands at the top level of browserctl (BH-7.4b).
        .target(
            name: "AutomatedChromeCLI",
            dependencies: [
                "ABChromium", "ABClient", "ABCore", "ABProtocol", "ABSystem", "ABTUI",
                "TerminalUI", "TerminalDriver", "HubCLI", "HubCatalog", "BrowserKit",
            ],
            swiftSettings: strict
        ),

        // Test support of the engine.
        engineTarget("ABFixtureServer", ["HubIPC", "ABCDP", "ABCore"]),
        .executableTarget(
            name: "ab-fake-browser", dependencies: ["ABCore"], swiftSettings: strict),

        // The agent test and the pages of the skills: the catalogs of all areas and their checks of the arguments. It runs no call.
        .executableTarget(
            name: "agent-test-server",
            dependencies: [
                "AutomatedChromeCLI", "BrowserKit", "GestureAutomationServer", "HubCatalog", "HubDaemon", "HubList", "HubMCP",
                "MacControl",
            ],
            path: "scripts/agent-test/server",
            swiftSettings: strict),

        engineTests("ABCoreTests", ["ABCore"]),
        engineTests("ABWebKitTests", ["ABCore", "ABWebKit", "BrowserKit", "HubCatalog"]),
        engineTests("ABProtocolTests", ["ABCore", "ABProtocol"]),
        engineTests("ABReaderTests", ["ABCore", "ABProtocol", "ABReader"]),
        engineTests("ABCDPTests", ["ABCore", "ABCDP", "ABFixtureServer"]),
        engineTests("ABPortalTests", ["ABPortal", "ABCore", "ABProtocol"]),
        engineTests("ABTUITests", ["ABCore", "ABProtocol", "ABTUI", "TerminalUI"]),
        engineTests(
            "ABDaemonTests",
            ["ABCore", "ABCDP", "ABProtocol", "ABReader", "ABDaemon", "ABSystem", "HubIPC", "ABFixtureServer"]),
        engineTests("ABChromiumTests", ["ABCore", "ABCDP", "ABChromium", "ABSystem", "ABFixtureServer"]),
        engineTests(
            "ABEndToEndTests",
            [
                "browserctl", "ab-fake-browser", "ABClient", "ABCore", "ABProtocol", "ABSystem", "ABTUI",
                "ABFixtureServer", "TerminalUI", "TerminalDriver",
            ]),

        // Reserved for the next stages
        .target(name: "HubCore", swiftSettings: strict),
        engineTests("HubCoreTests", ["HubCore"]),
        .testTarget(name: "MacControlTests", dependencies: ["MacControl"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .target(name: "HubInput", dependencies: ["HubCore"], swiftSettings: strict),
        engineTests("HubInputTests", ["HubInput"]),
        engineTests("HubIPCTests", ["HubIPC"]),
        .target(name: "HubIPC", dependencies: ["HubCore"], swiftSettings: strict),
        engineTarget("HubCatalog"),
        engineTests("HubCatalogTests", ["HubCatalog"]),
        .target(name: "HubMCP", dependencies: ["HubCore", "HubCatalog"], swiftSettings: strict),
        .target(name: "HubCLI", dependencies: ["HubCore"], swiftSettings: strict),
        engineTests("HubCLITests", ["HubList", "HubMCP", "HubCLI", "AutomatedChromeCLI", "GestureAutomationServer", "BrowserKit"]),
        .target(name: "HubApproval", dependencies: ["HubCore", "HubIPC"], swiftSettings: strict),
        .target(name: "SimulatorPanel", dependencies: ["GestureKit", "GestureStageKit"], resources: [.copy("Resources/Icons")], swiftSettings: [.swiftLanguageMode(.v5)]),
        .target(name: "MacPanel", dependencies: ["MacControl", "HubCore"], swiftSettings: strict),
        engineTests("MacPanelTests", ["MacPanel", "MacControl", "HubCore"]),
        .target(name: "BrowserPanel", dependencies: ["BrowserKit", "ABPortal"], swiftSettings: strict),
        engineTests("BrowserPanelTests", ["BrowserPanel", "ABPortal", "ABCore", "ABProtocol", "BrowserKit"]),
        .target(name: "HubList", dependencies: ["HubMCP", "HubCatalog", "GestureAutomationServer", "MacControl",
                                                 "BrowserKit", "AutomatedChromeCLI"], swiftSettings: strict),
        .target(name: "HubServer", dependencies: ["HubList", "HubCore", "HubIPC", "HubMCP", "HubApproval", "HubInput", "GestureAutomationServer", "MacControl",
                                                   "HubCatalog", "BrowserKit", "HubDaemon", "HubRemote", "AutomatedChromeCLI", "ABCore", "ABProtocol", "ABSystem"], swiftSettings: strict),
        engineTests("HubServerTests", ["ABFixtureServer", "ABProtocol", "ABWebKit", "PhysicalDeviceKit", "SimulatorCoordination", "HubList", "HubServer", "ABPortal", "HubMCP", "HubCore", "HubIPC", "HubCatalog", "HubDaemon", "MacControl", "BrowserKit", "ABCore", "ABDaemon", "AutomatedChromeCLI", "GestureAutomationServer", "HubRemote", "HubApproval", "ABRemote", "gesturectl"]),
    ]
)

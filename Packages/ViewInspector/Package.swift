// swift-tools-version:6.2
// ViewInspector is a standalone package: the opt-in 3D view hierarchy inspector for debug-signed
// Simulator apps. It depends on Apple OS and Xcode frameworks only (no third-party packages) and
// MUST NOT import GestureKit or the GestureHub app. The root Package.swift links it into the GestureHub
// app target only (gesturectl and GestureKit do not link it).
import PackageDescription

let package = Package(
    name: "ViewInspector",
    platforms: [.macOS(.v15)],
    products: [.library(name: "ViewInspector", targets: ["ViewInspector"])],
    targets: [
        .target(
            name: "ViewInspector",
            path: ".",
            exclude: ["Tests", "NOTICE.md"],
            sources: ["Sources/ViewInspector"],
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
    ]
)

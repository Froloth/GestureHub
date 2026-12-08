// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "GestureHub",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "GestureHub", targets: ["GestureHub"]),
        .executable(name: "gesturectl", targets: ["gesturectl"]),
        .library(name: "GestureKit", targets: ["GestureKit"]),
    ],
    dependencies: [
        // 3D 뷰 검사(MIT, Packages/ViewInspector/NOTICE.md). GestureHub 앱만 링크하고 GestureKit은 링크하지 않는다.
        .package(path: "Packages/ViewInspector"),
    ],
    targets: [
        .target(
            name: "SimBridge",
            path: "Sources/SimBridge",
            cSettings: [.unsafeFlags(["-fobjc-arc"])],
            linkerSettings: [
                .linkedFramework("Foundation"),
                .linkedFramework("AppKit"),
                .linkedFramework("IOSurface"),
            ]
        ),
        .target(
            name: "GestureKit",
            dependencies: ["SimBridge"],
            path: "Sources/GestureKit",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "gesturectl",
            dependencies: ["GestureKit"],
            path: "Sources/gesturectl",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "GestureHub",
            dependencies: ["GestureKit", .product(name: "ViewInspector", package: "ViewInspector")],
            path: "Sources/GestureHub",
            resources: [.copy("Resources/Icons")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "GestureKitTests",
            dependencies: ["GestureKit"],
            path: "Tests/GestureKitTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)

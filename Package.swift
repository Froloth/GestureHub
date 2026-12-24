// swift-tools-version:6.2
import Foundation
import PackageDescription

let isManagedCheckout = Context.packageDirectory.contains("/.build/checkouts/")
    || Context.packageDirectory.contains("/SourcePackages/checkouts/")
let forceRemote = Context.environment["GESTUREHUB_FORCE_REMOTE"] == "1"

func resolveDependency(
    envKey: String,
    siblingName: String,
    url: String,
    from version: Version
) -> (dependency: Package.Dependency, packageName: String) {
    if let path = Context.environment[envKey], !path.isEmpty {
        let parts = path.split(separator: "/").filter { !$0.isEmpty && $0 != "." }
        let derived = parts.last.map(String.init)
        let pkgName = (derived != nil && derived != "..") ? derived! : siblingName
        return (.package(path: path), pkgName)
    }
    if !isManagedCheckout, !forceRemote {
        let siblingManifest = URL(fileURLWithPath: Context.packageDirectory)
            .deletingLastPathComponent()
            .appendingPathComponent("\(siblingName)/Package.swift").path
        if FileManager.default.fileExists(atPath: siblingManifest) {
            return (.package(path: "../\(siblingName)"), siblingName)
        }
    }
    return (.package(url: url, from: version), siblingName)
}

let gestureKit = resolveDependency(
    envKey: "GESTUREKIT_PATH",
    siblingName: "GestureKit",
    url: "https://github.com/Froloth/GestureKit.git",
    from: "2.3.1"
)

let gestureStageKit = resolveDependency(
    envKey: "GESTURESTAGEKIT_PATH",
    siblingName: "GestureStageKit",
    url: "https://github.com/Froloth/GestureStageKit.git",
    from: "2.3.0"
)

let package = Package(
    name: "GestureHub",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "GestureHub", targets: ["GestureHub"]),
    ],
    dependencies: [
        gestureKit.dependency,
        gestureStageKit.dependency,
    ],
    targets: [
        .executableTarget(
            name: "GestureHub",
            dependencies: [
                .product(name: "GestureKit", package: gestureKit.packageName),
                .product(name: "SimBridge", package: gestureKit.packageName),
                .product(name: "GestureStageKit", package: gestureStageKit.packageName),
                .product(name: "SimulatorStageUI", package: gestureStageKit.packageName),
                .product(name: "ViewInspector", package: gestureStageKit.packageName),
            ],
            path: "Sources/GestureHub",
            resources: [.copy("Resources/Icons")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)

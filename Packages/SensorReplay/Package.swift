// swift-tools-version: 5.9
// SensorReplay is a standalone MIT-licensed SDK that test apps embed (Embed & Sign).
// It MUST NOT depend on GestureHub/GestureKit (GPL-3.0); the root Package.swift does not depend on it either.
import PackageDescription

let package = Package(
    name: "SensorReplay",
    platforms: [.iOS(.v17), .watchOS(.v10), .macOS(.v14)],
    products: [.library(name: "SensorReplay", type: .dynamic, targets: ["SensorReplay"])],
    targets: [
        .target(name: "SensorReplay"),
        .testTarget(name: "SensorReplayTests", dependencies: ["SensorReplay"]),
    ]
)

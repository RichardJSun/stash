// swift-tools-version:6.2
import PackageDescription

// Root package: pure modules build and test on Linux. AppKit/SwiftUI modules are wrapped in
// `#if canImport(AppKit)` so `swift build` on Linux compiles them to empty modules.
let root = "Packages/StashKit"
let package = Package(
    name: "Stash",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "StashKit", targets: ["StashCore", "DragDetection", "ShelfWindowing", "ShelfUI"]),
        .executable(name: "Stash", targets: ["Stash"]),
    ],
    targets: [
        .target(name: "StashCore", path: "\(root)/Sources/StashCore"),
        .target(name: "DragDetection", dependencies: ["StashCore"], path: "\(root)/Sources/DragDetection"),
        .target(name: "ShelfUI", dependencies: ["StashCore"], path: "\(root)/Sources/ShelfUI"),
        .target(name: "ShelfWindowing", dependencies: ["StashCore", "ShelfUI"], path: "\(root)/Sources/ShelfWindowing"),
        .executableTarget(
            name: "Stash",
            dependencies: ["StashCore", "DragDetection", "ShelfWindowing", "ShelfUI"],
            path: "Apps/Stash/Sources"
        ),
        .testTarget(name: "StashCoreTests", dependencies: ["StashCore"], path: "\(root)/Tests/StashCoreTests"),
        .testTarget(name: "DragDetectionTests", dependencies: ["DragDetection"], path: "\(root)/Tests/DragDetectionTests"),
    ],
    swiftLanguageModes: [.v6]
)

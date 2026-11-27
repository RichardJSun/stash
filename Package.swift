// swift-tools-version:6.2
import PackageDescription

// Root package: pure modules build and test on Linux. AppKit/SwiftUI modules are wrapped in
// `#if canImport(AppKit)` so `swift build` on Linux compiles them to empty modules.
let root = "Packages/StashKit"
let package = Package(
    name: "Stash",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "StashKit", targets: ["StashCore", "ActionsCore", "Actions", "CloudUpload", "CloudSharing", "FolderWatch", "DragDetection", "Preferences", "DropIntake", "ShelfWindowing", "ShelfUI"]),
        .executable(name: "Stash", targets: ["Stash"]),
    ],
    targets: [
        .target(name: "StashCore", path: "\(root)/Sources/StashCore"),
        .target(name: "DragDetection", dependencies: ["StashCore"], path: "\(root)/Sources/DragDetection"),
        .target(name: "ActionsCore", dependencies: ["StashCore"], path: "\(root)/Sources/ActionsCore"),
        .target(
            name: "Actions", dependencies: ["StashCore", "ActionsCore", "ShelfUI", "ShelfWindowing", "Preferences", "DropIntake"],
            path: "\(root)/Sources/Actions"
        ),
        .target(name: "CloudUpload", dependencies: ["StashCore"], path: "\(root)/Sources/CloudUpload"),
        .target(
            name: "CloudSharing", dependencies: ["StashCore", "CloudUpload", "ActionsCore", "Actions", "Preferences", "ShelfUI", "ShelfWindowing"],
            path: "\(root)/Sources/CloudSharing"
        ),
        .target(name: "FolderWatch", dependencies: ["StashCore"], path: "\(root)/Sources/FolderWatch"),
        .target(name: "Preferences", dependencies: ["StashCore", "DragDetection", "ActionsCore", "FolderWatch", "CloudUpload"], path: "\(root)/Sources/Preferences"),
        .target(name: "DropIntake", dependencies: ["StashCore"], path: "\(root)/Sources/DropIntake"),
        .target(name: "ShelfUI", dependencies: ["StashCore"], path: "\(root)/Sources/ShelfUI"),
        .target(
            name: "ShelfWindowing", dependencies: ["StashCore", "ShelfUI", "DropIntake", "Preferences"],
            path: "\(root)/Sources/ShelfWindowing"
        ),
        .executableTarget(
            name: "Stash",
            dependencies: ["StashCore", "ActionsCore", "Actions", "CloudUpload", "CloudSharing", "FolderWatch", "DragDetection", "Preferences", "DropIntake", "ShelfWindowing", "ShelfUI"],
            path: "Apps/Stash/Sources"
        ),
        // App extensions: real bundles are built by xcodebuild (project.yml); these targets let Linux
        // cross-builds type-check them (scripts/typecheck-extensions.sh).
        .target(name: "StashShareExtension", path: "Extensions/ShareExtension", exclude: ["Info.plist"]),
        .target(name: "StashWidgetsExtension", path: "Extensions/Widgets", exclude: ["Info.plist"]),
        .testTarget(name: "StashCoreTests", dependencies: ["StashCore"], path: "\(root)/Tests/StashCoreTests"),
        .testTarget(name: "ActionsCoreTests", dependencies: ["ActionsCore"], path: "\(root)/Tests/ActionsCoreTests"),
        .testTarget(name: "CloudUploadTests", dependencies: ["CloudUpload"], path: "\(root)/Tests/CloudUploadTests"),
        .testTarget(name: "FolderWatchTests", dependencies: ["FolderWatch"], path: "\(root)/Tests/FolderWatchTests"),
        .testTarget(name: "PreferencesTests", dependencies: ["Preferences"], path: "\(root)/Tests/PreferencesTests"),
        .testTarget(name: "DragDetectionTests", dependencies: ["DragDetection"], path: "\(root)/Tests/DragDetectionTests"),
    ],
    swiftLanguageModes: [.v6]
)

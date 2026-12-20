// swift-tools-version: 6.2
import PackageDescription

/// Every scoped folder carries an `AGENTS.md` plus its `CLAUDE.md` symlink. SwiftPM warns about unhandled files inside a
/// target, so each folder that has them is listed here.
func guidanceFiles(in folders: String...) -> [String] {
    folders.flatMap { folder in
        let prefix = folder.isEmpty ? "" : "\(folder)/"
        return ["\(prefix)AGENTS.md", "\(prefix)CLAUDE.md"]
    }
}

/// Swift 6 concurrency defaults shared by every target.
let upcomingFeatures: [SwiftSetting] = [
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances")
]

/// UI targets run on the main actor unless a declaration opts out with `nonisolated`. `iOS/project.yml` restates both
/// settings lists for the iOS app.
let mainActorByDefault: [SwiftSetting] = upcomingFeatures + [.defaultIsolation(MainActor.self)]

let package = Package(
    name: "Markneat",
    platforms: [.macOS(.v26), .iOS(.v26), .watchOS(.v26)],
    products: [
        .executable(name: "Markneat", targets: ["Markneat"]),
        .library(name: "MarkneatKit", targets: ["MarkneatKit"]),
        .library(name: "MarkneatWidgetData", targets: ["MarkneatWidgetData"]),
        .library(name: "MarkneatWidgetIntents", targets: ["MarkneatWidgetIntents"]),
        .library(name: "MarkneatWidgets", targets: ["MarkneatWidgets"]),
        .library(name: "MarkneatEditorCore", targets: ["MarkneatEditorCore"]),
        .library(name: "MarkneatAppCore", targets: ["MarkneatAppCore"]),
        .library(name: "MarkneatUI", targets: ["MarkneatUI"]),
        .library(name: "MarkneatSnapshotSupport", targets: ["MarkneatSnapshotSupport"]),
        .library(name: "MarkneatTestSupport", targets: ["MarkneatTestSupport"])
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-cmark.git", exact: "0.9.0"),
        .package(url: "https://github.com/pointfreeco/swift-snapshot-testing.git", exact: "1.19.7")
    ],
    targets: [
        // What the apps and their widget extension share, which keeps the extension off Kit: Foundation only.
        .target(
            name: "MarkneatWidgetData",
            swiftSettings: upcomingFeatures
        ),
        .target(
            name: "MarkneatWidgetIntents",
            dependencies: ["MarkneatWidgetData"],
            swiftSettings: upcomingFeatures
        ),
        // The widgets, apart from the extension's entry point, so tests can host their views.
        .target(
            name: "MarkneatWidgets",
            dependencies: ["MarkneatWidgetData", "MarkneatWidgetIntents"],
            swiftSettings: upcomingFeatures
        ),
        .target(
            name: "MarkneatKit",
            dependencies: [
                "MarkneatWidgetData",
                .product(name: "cmark-gfm", package: "swift-cmark"),
                .product(name: "cmark-gfm-extensions", package: "swift-cmark")
            ],
            exclude: guidanceFiles(in: "", "Sync"),
            swiftSettings: upcomingFeatures
        ),
        // What only the Mac app runs: app updates, FSEvents, and the entitlement and provisioning profile checks.
        .target(
            name: "MarkneatKitMac",
            dependencies: ["MarkneatKit"],
            exclude: guidanceFiles(in: ""),
            swiftSettings: upcomingFeatures
        ),
        // The editor's rendering, measuring, and drawing both apps share; its one `#if os` lives in `Platform.swift`.
        .target(
            name: "MarkneatEditorCore",
            dependencies: ["MarkneatKit"],
            exclude: guidanceFiles(in: ""),
            swiftSettings: mainActorByDefault
        ),
        .target(
            name: "MarkneatEditor",
            dependencies: ["MarkneatKit", "MarkneatEditorCore"],
            exclude: guidanceFiles(in: ""),
            swiftSettings: mainActorByDefault
        ),
        // The services, sync, router, and lifecycle the apps share, apart from the editor, which watchOS can't build.
        .target(
            name: "MarkneatAppCore",
            dependencies: ["MarkneatKit", "MarkneatWidgetData", "MarkneatWidgetIntents"],
            exclude: guidanceFiles(in: ""),
            swiftSettings: mainActorByDefault
        ),
        // The view models and views both apps share; its one `#if os` lives in `Platform.swift`.
        .target(
            name: "MarkneatUI",
            dependencies: ["MarkneatKit", "MarkneatWidgetData", "MarkneatEditorCore", "MarkneatAppCore"],
            exclude: guidanceFiles(in: "ViewModels", "Views"),
            swiftSettings: mainActorByDefault
        ),
        .executableTarget(
            name: "Markneat",
            dependencies: [
                "MarkneatKit", "MarkneatKitMac", "MarkneatEditorCore", "MarkneatEditor", "MarkneatAppCore", "MarkneatUI",
                "MarkneatWidgetData", "MarkneatWidgetIntents"
            ],
            exclude: guidanceFiles(in: "App", "ViewModels", "Views"),
            swiftSettings: mainActorByDefault
        ),
        // The Quick Look extensions `scripts/desktop/build.sh` embeds in the app: an app extension's executable starts
        // at `NSExtensionMain`, which loads the principal class its Info.plist names, so these targets have no `main`.
        .executableTarget(
            name: "MarkneatQuickLookPreview",
            dependencies: ["MarkneatKit"],
            swiftSettings: upcomingFeatures + [.unsafeFlags(["-application-extension"])],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain", "-Xlinker", "-application_extension"])]
        ),
        .executableTarget(
            name: "MarkneatQuickLookThumbnail",
            dependencies: ["MarkneatKit", "MarkneatEditorCore", "MarkneatEditor"],
            swiftSettings: upcomingFeatures + [.unsafeFlags(["-application-extension"])],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain", "-Xlinker", "-application_extension"])]
        ),
        // The widget extension `scripts/desktop/build.sh` embeds, which links neither Kit nor the editor: WidgetKit ends an
        // extension past a few tens of megabytes.
        .executableTarget(
            name: "MarkneatWidgetsExtension",
            dependencies: ["MarkneatWidgets", "MarkneatWidgetIntents"],
            swiftSettings: upcomingFeatures + [.unsafeFlags(["-application-extension"])],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain", "-Xlinker", "-application_extension"])]
        ),
        // `scripts/desktop/benchmark.sh`: the scroll, source-mode, and edit benchmarks, checked against Markneat's
        // performance targets.
        .executableTarget(
            name: "MarkneatBenchmarks",
            dependencies: ["MarkneatKit", "MarkneatEditorCore", "MarkneatEditor"],
            swiftSettings: mainActorByDefault
        ),
        // Clocks, folders, and waits every test target shares.
        .target(
            name: "MarkneatTestSupport",
            path: "Tests/MarkneatTestSupport",
            swiftSettings: upcomingFeatures
        ),
        // The snapshot settings the apps' test targets share; each hosts views its own way. Never give it one of the apps'
        // modules (`iOS/AGENTS.md`).
        .target(
            name: "MarkneatSnapshotSupport",
            dependencies: [.product(name: "SnapshotTesting", package: "swift-snapshot-testing")],
            path: "Tests/MarkneatSnapshotSupport",
            swiftSettings: upcomingFeatures
        ),
        .testTarget(
            name: "MarkneatKitTests",
            dependencies: ["MarkneatKit", "MarkneatWidgetData", "MarkneatTestSupport"],
            resources: [.copy("Fixtures")],
            swiftSettings: upcomingFeatures
        ),
        .testTarget(
            name: "MarkneatKitMacTests",
            dependencies: ["MarkneatKitMac", "MarkneatTestSupport"],
            swiftSettings: upcomingFeatures
        ),
        .testTarget(
            name: "MarkneatEditorCoreTests",
            dependencies: ["MarkneatEditorCore", "MarkneatTestSupport"],
            swiftSettings: mainActorByDefault
        ),
        .testTarget(
            name: "MarkneatEditorTests",
            dependencies: ["MarkneatEditorCore", "MarkneatEditor", "MarkneatTestSupport"],
            swiftSettings: mainActorByDefault
        ),
        .testTarget(
            name: "MarkneatBenchmarksTests",
            dependencies: ["MarkneatBenchmarks", "MarkneatEditorCore", "MarkneatEditor"],
            swiftSettings: mainActorByDefault
        ),
        .testTarget(
            name: "MarkneatTests",
            dependencies: [
                "Markneat",
                "MarkneatAppCore",
                "MarkneatUI",
                "MarkneatKit",
                "MarkneatKitMac",
                "MarkneatTestSupport",
                "MarkneatSnapshotSupport",
                "MarkneatWidgets",
                "MarkneatWidgetIntents"
            ],
            exclude: guidanceFiles(in: "Snapshots") + ["Snapshots/__Snapshots__"],
            swiftSettings: mainActorByDefault
        )
    ]
)

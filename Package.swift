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

/// UI targets run on the main actor unless a declaration opts out with `nonisolated`.
let mainActorByDefault: [SwiftSetting] = upcomingFeatures + [.defaultIsolation(MainActor.self)]

let package = Package(
    name: "Markneat",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "Markneat", targets: ["Markneat"])
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-cmark.git", exact: "0.9.0"),
        .package(url: "https://github.com/pointfreeco/swift-snapshot-testing.git", exact: "1.19.7")
    ],
    targets: [
        .target(
            name: "MarkneatKit",
            dependencies: [
                .product(name: "cmark-gfm", package: "swift-cmark"),
                .product(name: "cmark-gfm-extensions", package: "swift-cmark")
            ],
            exclude: guidanceFiles(in: "", "Sync", "Updates"),
            swiftSettings: upcomingFeatures
        ),
        .target(
            name: "MarkneatEditor",
            dependencies: ["MarkneatKit"],
            exclude: guidanceFiles(in: "", "Images"),
            swiftSettings: mainActorByDefault
        ),
        .executableTarget(
            name: "Markneat",
            dependencies: ["MarkneatKit", "MarkneatEditor"],
            exclude: guidanceFiles(in: "App", "ViewModels", "Views", "Views/Settings", "Views/Sidebar/Drag"),
            swiftSettings: mainActorByDefault
        ),
        // The Quick Look extensions `scripts/build.sh` embeds in the app: an app extension's executable starts at
        // `NSExtensionMain`, which loads the principal class its Info.plist names, so these targets have no `main`.
        .executableTarget(
            name: "MarkneatQuickLookPreview",
            dependencies: ["MarkneatKit"],
            swiftSettings: upcomingFeatures + [.unsafeFlags(["-application-extension"])],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain", "-Xlinker", "-application_extension"])]
        ),
        .executableTarget(
            name: "MarkneatQuickLookThumbnail",
            dependencies: ["MarkneatKit", "MarkneatEditor"],
            swiftSettings: upcomingFeatures + [.unsafeFlags(["-application-extension"])],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain", "-Xlinker", "-application_extension"])]
        ),
        // `scripts/benchmark.sh`: the scroll, source-mode, and edit benchmarks, checked against Markneat's performance targets.
        .executableTarget(
            name: "MarkneatBenchmarks",
            dependencies: ["MarkneatKit", "MarkneatEditor"],
            swiftSettings: mainActorByDefault
        ),
        // Clocks, folders, and waits every test target shares.
        .target(
            name: "MarkneatTestSupport",
            path: "Tests/MarkneatTestSupport",
            swiftSettings: upcomingFeatures
        ),
        .testTarget(
            name: "MarkneatKitTests",
            dependencies: ["MarkneatKit", "MarkneatTestSupport"],
            resources: [.copy("Fixtures")],
            swiftSettings: upcomingFeatures
        ),
        .testTarget(
            name: "MarkneatEditorTests",
            dependencies: ["MarkneatEditor", "MarkneatTestSupport"],
            swiftSettings: mainActorByDefault
        ),
        .testTarget(
            name: "MarkneatBenchmarksTests",
            dependencies: ["MarkneatBenchmarks", "MarkneatEditor"],
            swiftSettings: mainActorByDefault
        ),
        .testTarget(
            name: "MarkneatTests",
            dependencies: [
                "Markneat",
                "MarkneatKit",
                "MarkneatTestSupport",
                .product(name: "SnapshotTesting", package: "swift-snapshot-testing")
            ],
            exclude: guidanceFiles(in: "Snapshots") + ["Snapshots/__Snapshots__"],
            swiftSettings: mainActorByDefault
        )
    ]
)

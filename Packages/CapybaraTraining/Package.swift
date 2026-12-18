// swift-tools-version: 6.2
import PackageDescription

// Shared settings mirror the iOS app target's build settings exactly:
// SWIFT_VERSION = 5.0, SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor, and
// SWIFT_APPROACHABLE_CONCURRENCY = YES — which expands to the five upcoming
// features enabled below (NonisolatedNonsendingByDefault, InferIsolatedConformances,
// InferSendableFromCaptures, DisableOutwardActorInference, GlobalActorIsolatedTypesUsability).
let sharedSwiftSettings: [SwiftSetting] = [
    .swiftLanguageMode(.v5),
    .defaultIsolation(MainActor.self),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
    .enableUpcomingFeature("InferSendableFromCaptures"),
    .enableUpcomingFeature("DisableOutwardActorInference"),
    .enableUpcomingFeature("GlobalActorIsolatedTypesUsability"),
    // Code review L13: complete concurrency checking (Swift 6's data-race checks as
    // diagnostics), with the app target's SWIFT_STRICT_CONCURRENCY = complete.
    .enableExperimentalFeature("StrictConcurrency"),
    // A warning nobody reads is often a later bug (concurrency, deprecated API); like the app
    // target (SWIFT_TREAT_WARNINGS_AS_ERRORS), the package doesn't build with one.
    .treatAllWarnings(as: .error)
]

// Self-contained training domain for the standalone Capybara iOS app: SwiftData models,
// strength engines, the exercise catalog and persistence — no external dependencies.
//
// macOS is a supported platform so the package tests run via `swift test` on the dev Mac, and for
// the optional Mac MCP server (`Packages/CapybaraMCP`, issue #524), which links it only for the
// exchange formats and plan validators and never opens a store. Because the iOS app links
// exclusively this module, there is no duplicated-@Model type identity across a single image.
let package = Package(
    name: "CapybaraTraining",
    platforms: [
        .macOS("26.4"),
        .iOS("26.0")
    ],
    products: [
        .library(name: "CapybaraTraining", targets: ["CapybaraTraining"]),
        // Issue #954: the color schemes, their roles and contrast, Foundation-only and without
        // SwiftData, so the app and its widget/Live Activity extension share them; issue #962
        // adds the widget's week snapshot and the ride Live Activity's status.
        .library(name: "CapybaraDesignTokens", targets: ["CapybaraDesignTokens"])
    ],
    targets: [
        .target(
            name: "CapybaraTraining",
            // Issue #962: the widget's week snapshot and the ride Live Activity's status are
            // built here from the training model, as types of the shared library.
            dependencies: ["CapybaraDesignTokens"],
            swiftSettings: sharedSwiftSettings
        ),
        .target(
            name: "CapybaraDesignTokens",
            swiftSettings: sharedSwiftSettings
        ),
        // Shared test fixture (TestSchema). A regular target (not testTarget) so it stays
        // linkable by the test target; never shipped.
        .target(
            name: "CapybaraTrainingTestSupport",
            dependencies: ["CapybaraTraining"],
            swiftSettings: sharedSwiftSettings
        ),
        .testTarget(
            name: "CapybaraTrainingTests",
            dependencies: ["CapybaraTraining", "CapybaraTrainingTestSupport", "CapybaraDesignTokens"],
            // Issue #895: the stored-data snapshot and the frozen backups, read by path.
            exclude: ["Fixtures"],
            swiftSettings: sharedSwiftSettings
        ),
        .testTarget(
            name: "CapybaraDesignTokensTests",
            dependencies: ["CapybaraDesignTokens"],
            swiftSettings: sharedSwiftSettings
        )
    ]
)

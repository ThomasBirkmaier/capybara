// swift-tools-version: 6.2
import PackageDescription

// Same language settings as CapybaraTraining (and the app target), so shared types behave alike.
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

// Issue #524: a local MCP server (stdio) for Claude Desktop on the Mac. It reads the Claude
// exchange files the app writes (`capybara.export` v2) and can drop a validated `.capyplan` into the
// same folder. It never touches the app's store and opens no network connection.
//
// The app doesn't link this package; it exists only for the Mac. `CapybaraMCPCore` holds every
// rule (testable), `capybara-mcp` is the thin stdin/stdout loop around it.
let package = Package(
    name: "CapybaraMCP",
    platforms: [
        .macOS("26.4")
    ],
    products: [
        .executable(name: "capybara-mcp", targets: ["capybara-mcp"])
    ],
    dependencies: [
        .package(path: "../CapybaraTraining")
    ],
    targets: [
        .target(
            name: "CapybaraMCPCore",
            dependencies: [.product(name: "CapybaraTraining", package: "CapybaraTraining")],
            swiftSettings: sharedSwiftSettings
        ),
        .executableTarget(
            name: "capybara-mcp",
            dependencies: ["CapybaraMCPCore"],
            swiftSettings: sharedSwiftSettings
        ),
        .testTarget(
            name: "CapybaraMCPCoreTests",
            dependencies: ["CapybaraMCPCore", .product(name: "CapybaraTraining", package: "CapybaraTraining")],
            swiftSettings: sharedSwiftSettings
        )
    ]
)

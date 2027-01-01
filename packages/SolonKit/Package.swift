// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SolonKit",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "SolonCore", targets: ["SolonCore"]),
        .library(name: "SolonContext", targets: ["SolonContext"]),
        .library(name: "SolonProviders", targets: ["SolonProviders"]),
        .library(name: "SolonActions", targets: ["SolonActions"]),
        .library(name: "SolonUI", targets: ["SolonUI"]),
    ],
    dependencies: [
        // Parses the Markdown that models write. Before 1.0, minor versions can break the API.
        .package(
            url: "https://github.com/swiftlang/swift-markdown", .upToNextMinor(from: "0.9.0"))
    ],
    targets: [
        // Pure Swift: the Action model, registry, matching. No AppKit, so it stays fast to test.
        .target(name: "SolonCore"),
        // Reads what the user is looking at: frontmost app, selection, Finder, browser.
        .target(name: "SolonContext", dependencies: ["SolonCore"]),
        // Model providers: Apple Intelligence today; Claude, OpenAI and agent CLIs later.
        .target(name: "SolonProviders", dependencies: ["SolonCore"]),
        // Built-in actions: open apps, change selected text, and later windows and files.
        .target(name: "SolonActions", dependencies: ["SolonCore", "SolonProviders"]),
        // SwiftUI views and view models for the panel and Settings.
        .target(
            name: "SolonUI",
            dependencies: [
                "SolonCore", "SolonProviders", "SolonActions",
                .product(name: "Markdown", package: "swift-markdown"),
            ]),
        .testTarget(name: "SolonCoreTests", dependencies: ["SolonCore"]),
        .testTarget(name: "SolonContextTests", dependencies: ["SolonContext", "SolonCore"]),
        .testTarget(name: "SolonProvidersTests", dependencies: ["SolonProviders"]),
        .testTarget(
            name: "SolonUITests",
            dependencies: ["SolonUI", "SolonCore", "SolonProviders", "SolonActions"]),
        .testTarget(
            name: "SolonActionsTests",
            dependencies: ["SolonActions", "SolonCore", "SolonProviders"]),
    ]
)

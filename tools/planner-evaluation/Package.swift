// swift-tools-version: 6.2
import PackageDescription

// Separate from SolonKit so that `make test` never waits for a model.
let package = Package(
    name: "planner-evaluation",
    platforms: [.macOS(.v26)],
    dependencies: [.package(path: "../../packages/SolonKit")],
    targets: [
        .executableTarget(
            name: "planner-evaluation",
            dependencies: [
                .product(name: "SolonActions", package: "SolonKit"),
                .product(name: "SolonCore", package: "SolonKit"),
                .product(name: "SolonProviders", package: "SolonKit"),
            ], path: "Sources")
    ]
)

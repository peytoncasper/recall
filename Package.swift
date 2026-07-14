// swift-tools-version: 5.10

import PackageDescription

let package = Package(
    name: "Recall",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "RecallCore", targets: ["RecallCore"]),
        .executable(name: "recall", targets: ["RecallCLI"]),
        .executable(name: "RecallApp", targets: ["RecallApp"]),
    ],
    targets: [
        .target(
            name: "RecallCore",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("CoreServices"),
            ]
        ),
        .executableTarget(name: "RecallCLI", dependencies: ["RecallCore"]),
        .executableTarget(name: "RecallApp", dependencies: ["RecallCore"]),
        .testTarget(name: "RecallCoreTests", dependencies: ["RecallCore"]),
    ]
)

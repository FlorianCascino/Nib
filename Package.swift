// swift-tools-version:6.2
import PackageDescription

// Same concurrency setup the Xcode project had: Swift 6, MainActor by default,
// approachable concurrency.
let swiftSettings: [SwiftSetting] = [
    .defaultIsolation(MainActor.self),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
    .enableUpcomingFeature("InferIsolatedConformances"),
]

let package = Package(
    name: "Nib",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(
            name: "Nib",
            path: "Nib",
            swiftSettings: swiftSettings
        ),
        .testTarget(
            name: "NibTests",
            dependencies: ["Nib"],
            path: "NibTests",
            swiftSettings: swiftSettings
        ),
    ]
)

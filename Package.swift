// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "WindowGrid",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "WindowGrid"),
        .testTarget(name: "WindowGridTests", dependencies: ["WindowGrid"]),
    ],
    // AX and Carbon are C APIs that predate Swift 6 concurrency checks
    swiftLanguageModes: [.v5]
)

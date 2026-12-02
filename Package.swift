// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Dockmission",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Dockmission"),
        .testTarget(name: "DockmissionTests", dependencies: ["Dockmission"]),
    ],
    // AX and Carbon are C APIs that predate Swift 6 concurrency checks
    swiftLanguageModes: [.v5]
)

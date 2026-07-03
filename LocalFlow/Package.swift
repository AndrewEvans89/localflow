// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "LocalFlow",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "LocalFlowCore"),
        .executableTarget(
            name: "LocalFlow",
            dependencies: ["LocalFlowCore"]
        ),
        .testTarget(
            name: "LocalFlowCoreTests",
            dependencies: ["LocalFlowCore"]
        ),
    ]
)

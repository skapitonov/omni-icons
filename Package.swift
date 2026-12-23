// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "omni-icons",
    platforms: [.macOS(.v14), .iOS(.v17), .tvOS(.v17), .watchOS(.v10), .visionOS(.v1)],
    products: [
        .library(name: "OmniIcons", targets: ["OmniIcons"]),
        .executable(name: "omni", targets: ["omni"]),
    ],
    targets: [
        .target(name: "OmniIcons", resources: [.process("Resources")]),
        .executableTarget(name: "omni", dependencies: ["OmniIcons"]),
        .testTarget(name: "OmniIconsTests", dependencies: ["OmniIcons"]),
    ]
)

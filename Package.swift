// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ThreadBoard",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "ThreadBoard"),
        .executableTarget(name: "Observe"),
        .testTarget(name: "ThreadBoardTests", dependencies: ["ThreadBoard"])
    ]
)

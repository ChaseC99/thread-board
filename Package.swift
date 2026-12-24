// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ThreadBoard",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/facebook/zstd.git", from: "1.5.7")
    ],
    targets: [
        .executableTarget(name: "ThreadBoard", dependencies: [.product(name: "libzstd", package: "zstd")]),
        .executableTarget(name: "Observe"),
        .testTarget(name: "ThreadBoardTests", dependencies: ["ThreadBoard"])
    ]
)

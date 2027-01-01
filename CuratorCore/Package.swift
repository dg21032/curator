// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "CuratorCore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [.library(name: "CuratorCore", targets: ["CuratorCore"])],
    targets: [
        .target(name: "CuratorCore"),
        .testTarget(name: "CuratorCoreTests", dependencies: ["CuratorCore"]),
    ]
)

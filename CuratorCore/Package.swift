// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "CuratorCore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [.library(name: "CuratorCore", targets: ["CuratorCore"])],
    targets: [
        .target(name: "CuratorCore", resources: [.copy("Resources/towns.bin"), .copy("Resources/places.json"), .copy("Resources/merges.txt")]),
        .testTarget(name: "CuratorCoreTests", dependencies: ["CuratorCore"]),
    ]
)

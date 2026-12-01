// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MikuSpace",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "MikuCore", targets: ["MikuCore"])],
    targets: [
        .target(name: "MikuCore", path: "Core"),
        .testTarget(name: "MikuCoreTests", dependencies: ["MikuCore"], path: "Tests")
    ]
)

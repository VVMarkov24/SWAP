// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SwapCore",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [
        .library(name: "SwapCore", targets: ["SwapCore"]),
    ],
    targets: [
        .target(name: "SwapCore"),
        .testTarget(name: "SwapCoreTests", dependencies: ["SwapCore"]),
    ]
)

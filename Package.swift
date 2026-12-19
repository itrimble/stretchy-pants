// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "StretchyPants",
    platforms: [.macOS("15.0")],
    products: [
        .library(name: "StretchyCore", targets: ["StretchyCore"]),
        .executable(name: "stretchy", targets: ["stretchy"]),
        .executable(name: "StretchyPants", targets: ["StretchyPants"]),
    ],
    targets: [
        .target(name: "StretchyCore"),
        .executableTarget(name: "stretchy", dependencies: ["StretchyCore"]),
        .executableTarget(name: "StretchyPants", dependencies: ["StretchyCore"]),
        .testTarget(name: "StretchyCoreTests", dependencies: ["StretchyCore"]),
    ]
)

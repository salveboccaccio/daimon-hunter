// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "DaimonHunter",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "daimond", targets: ["daimond"]),
        .executable(name: "DaimonHunterApp", targets: ["DaimonHunterApp"]),
    ],
    targets: [
        .target(name: "DaimonCore"),
        .executableTarget(name: "daimond", dependencies: ["DaimonCore"]),
        .executableTarget(name: "DaimonHunterApp", dependencies: ["DaimonCore"]),
        .testTarget(name: "DaimonCoreTests", dependencies: ["DaimonCore"]),
    ]
)

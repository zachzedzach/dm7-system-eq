// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DM7SystemEQ",
    platforms: [.macOS("15.0")],
    products: [
        .executable(name: "DM7SystemEQ", targets: ["DM7SystemEQ"])
    ],
    dependencies: [
        .package(url: "https://github.com/CJStanfield/CoreAudioTapKit.git", from: "0.1.0")
    ],
    targets: [
        .executableTarget(
            name: "DM7SystemEQ",
            dependencies: [.product(name: "CoreAudioTapKit", package: "CoreAudioTapKit")],
            path: "Sources/DM7SystemEQ",
            exclude: ["Resources"]
        ),
        .testTarget(
            name: "DM7SystemEQTests",
            dependencies: ["DM7SystemEQ"],
            path: "Tests/DM7SystemEQTests"
        )
    ],
    swiftLanguageModes: [.v5]
)

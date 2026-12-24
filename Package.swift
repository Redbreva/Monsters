// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Monsters",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "MonstersCore",
            targets: ["MonstersCore"]
        ),
        .executable(
            name: "MonstersApp",
            targets: ["MonstersApp"]
        )
    ],
    dependencies: [
        .package(url: "https://github.com/Redbreva/BBCGameKit.git", from: "1.4.0"),
    ],
    targets: [
        .target(
            name: "MonstersCore",
            dependencies: [.product(name: "BBCHighScores", package: "BBCGameKit")],
            path: "Sources/MonstersCore"
        ),
        .executableTarget(
            name: "MonstersApp",
            dependencies: [
                "MonstersCore",
                .product(name: "BBCController", package: "BBCGameKit"),
                .product(name: "BBCFrame", package: "BBCGameKit"),
                .product(name: "BBCAppShell", package: "BBCGameKit"),
            ],
            path: "Sources/MonstersApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("GameController"),
                .linkedFramework("CoreHaptics")
            ]
        ),
        .testTarget(
            name: "MonstersCoreTests",
            dependencies: ["MonstersCore"],
            path: "Tests/MonstersCoreTests"
        )
    ]
)

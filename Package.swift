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
    targets: [
        .target(
            name: "MonstersCore",
            path: "Sources/MonstersCore"
        ),
        .executableTarget(
            name: "MonstersApp",
            dependencies: ["MonstersCore"],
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

// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacCommander",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(name: "CoreModels", targets: ["CoreModels"]),
        .library(name: "CoreFileSystem", targets: ["CoreFileSystem"]),
        .library(name: "CoreOperations", targets: ["CoreOperations"]),
        .library(name: "CoreArchives", targets: ["CoreArchives"]),
        .library(name: "CoreNetwork", targets: ["CoreNetwork"]),
        .library(name: "ViewerEngine", targets: ["ViewerEngine"]),
        .library(name: "MacCommanderUI", targets: ["MacCommanderUI"]),
        .executable(name: "MacCommander", targets: ["MacCommanderApp"])
    ],
    targets: [
        .target(
            name: "CoreModels",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "CoreFileSystem",
            dependencies: ["CoreModels"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "CoreOperations",
            dependencies: ["CoreModels", "CoreFileSystem"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "CoreArchives",
            dependencies: ["CoreModels", "CoreFileSystem"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "CoreNetwork",
            dependencies: ["CoreModels", "CoreFileSystem"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "ViewerEngine",
            dependencies: ["CoreModels", "CoreFileSystem"],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .target(
            name: "MacCommanderUI",
            dependencies: [
                "CoreModels",
                "CoreFileSystem",
                "CoreOperations",
                "CoreArchives",
                "CoreNetwork",
                "ViewerEngine"
            ],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .executableTarget(
            name: "MacCommanderApp",
            dependencies: [
                "CoreModels",
                "CoreFileSystem",
                "CoreOperations",
                "CoreArchives",
                "CoreNetwork",
                "ViewerEngine",
                "MacCommanderUI"
            ],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "Tests",
            dependencies: [
                "CoreModels",
                "CoreFileSystem",
                "CoreOperations",
                "CoreArchives",
                "CoreNetwork",
                "ViewerEngine",
                "MacCommanderUI"
            ],
            path: "Tests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        )
    ],
    swiftLanguageModes: [.v6]
)

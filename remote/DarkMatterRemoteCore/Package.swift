// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DarkMatterRemoteCore",
    platforms: [
        .macOS(.v15),
        .iOS(.v17)
    ],
    products: [
        .library(
            name: "DarkMatterRemoteCore",
            targets: ["DarkMatterRemoteCore"]
        )
    ],
    targets: [
        .target(
            name: "DarkMatterRemoteCore",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "DarkMatterRemoteCoreTests",
            dependencies: ["DarkMatterRemoteCore"],
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)

// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DarkMatter",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "DarkMatter", targets: ["DarkMatter"])
    ],
    dependencies: [
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", .upToNextMajor(from: "1.0.0")),
        .package(path: "../remote/DarkMatterRemoteCore")
    ],
    targets: [
        .executableTarget(
            name: "DarkMatter",
            dependencies: [
                .product(name: "MCP", package: "swift-sdk"),
                .product(name: "DarkMatterRemoteCore", package: "DarkMatterRemoteCore")
            ],
            path: "Sources/DarkMatter",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ],
            linkerSettings: [
                .linkedFramework("CoreGraphics"),
                .linkedFramework("AppKit"),
                .linkedFramework("PDFKit"),
                .linkedFramework("UniformTypeIdentifiers"),
                .linkedFramework("Vision"),
                .linkedFramework("ImageIO"),
                .linkedFramework("Security")
            ]
        ),
        .testTarget(
            name: "DarkMatterTests",
            dependencies: ["DarkMatter"],
            path: "Tests/DarkMatterTests",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)

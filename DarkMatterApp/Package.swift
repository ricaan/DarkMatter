// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DarkMatter",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "DarkMatter", targets: ["DarkMatter"])
    ],
    targets: [
        .executableTarget(
            name: "DarkMatter",
            path: "Sources/DarkMatter",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ],
            linkerSettings: [
                .linkedFramework("ApplicationServices"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Speech"),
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

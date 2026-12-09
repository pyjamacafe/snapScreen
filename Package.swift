// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SnapScreen",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "SnapScreenCore",
            targets: ["SnapScreenCore"]
        ),
        .executable(
            name: "SnapScreen",
            targets: ["SnapScreen"]
        )
    ],
    targets: [
        .target(
            name: "SnapScreenCore",
            path: "Sources/SnapScreenCore"
        ),
        .executableTarget(
            name: "SnapScreen",
            dependencies: ["SnapScreenCore"],
            path: "Sources/SnapScreen",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("CryptoKit"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("SwiftUI")
            ]
        ),
        .testTarget(
            name: "SnapScreenTests",
            dependencies: ["SnapScreenCore"],
            path: "Tests/SnapScreenTests"
        )
    ]
)

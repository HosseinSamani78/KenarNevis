// swift-tools-version: 6.0
import Foundation
import PackageDescription

let packageRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let rustLibSearchPath = "\(packageRoot)/Libraries"
let handAuthoredSwiftSettings: [SwiftSetting] = [
    .unsafeFlags(["-warnings-as-errors"]),
]

let package = Package(
    name: "KenarNevis",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .library(name: "KenarNevisKit", targets: ["KenarNevisKit"]),
        .executable(name: "KenarNevis", targets: ["KenarNevis"]),
    ],
    targets: [
        .target(
            name: "KenarNevisCoreFFI",
            path: "Sources/KenarNevisCoreFFI",
            publicHeadersPath: "include"
        ),
        .target(
            name: "KenarNevisCoreBindings",
            dependencies: ["KenarNevisCoreFFI"],
            path: "Sources/KenarNevisCoreBindings",
            linkerSettings: [
                .unsafeFlags(["-L", rustLibSearchPath, "-lkenarnevis_core"]),
            ]
        ),
        .target(
            name: "KenarNevisKit",
            dependencies: ["KenarNevisCoreBindings"],
            path: "Sources/KenarNevisKit",
            resources: [
                .copy("../../Resources/Fonts"),
            ],
            swiftSettings: handAuthoredSwiftSettings,
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("CoreText"),
                .linkedFramework("Carbon"),
            ]
        ),
        .executableTarget(
            name: "KenarNevis",
            dependencies: ["KenarNevisKit"],
            path: "Sources/KenarNevisApp",
            swiftSettings: handAuthoredSwiftSettings
        ),
        .testTarget(
            name: "KenarNevisTests",
            dependencies: ["KenarNevisKit"],
            path: "Tests/KenarNevisTests",
            swiftSettings: handAuthoredSwiftSettings
        ),
    ],
    swiftLanguageModes: [.v5]
)

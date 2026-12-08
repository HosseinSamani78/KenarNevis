// swift-tools-version: 6.0
import Foundation
import PackageDescription

let packageRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let rustLibSearchPath = "\(packageRoot)/Libraries"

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
            path: "Sources/KenarNevisApp"
        ),
        .testTarget(
            name: "KenarNevisTests",
            dependencies: ["KenarNevisKit"],
            path: "Tests/KenarNevisTests"
        ),
    ],
    swiftLanguageModes: [.v5]
)

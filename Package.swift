// swift-tools-version:6.1

import PackageDescription

let package = Package(
    name: "swift-woff2",
    platforms: [
        .macOS(.v10_15), .iOS(.v13), .tvOS(.v13), .watchOS(.v6), .visionOS(.v1),
    ],
    products: [
        .library(
            name: "WOFF2",
            targets: ["WOFF2"]
        )
    ],
    traits: [
        .trait(
            name: "SystemBrotli",
            description:
                "Decodes WOFF2 with the system libbrotlidec where Apple's Compression framework is unavailable."
        )
    ],
    targets: [
        .target(
            name: "WOFF2",
            dependencies: [
                .target(name: "CZlib", condition: .when(platforms: [.linux, .android])),
                .target(name: "CBrotli", condition: .when(platforms: [.linux, .android], traits: ["SystemBrotli"])),
            ],
            path: "Sources",
            exclude: ["CBrotli", "CZlib"],
            swiftSettings: .upcomingFeatures
        ),
        .systemLibrary(
            name: "CZlib",
            path: "Sources/CZlib",
            providers: [.apt(["zlib1g-dev"])]
        ),
        .systemLibrary(
            name: "CBrotli",
            path: "Sources/CBrotli",
            providers: [.apt(["libbrotli-dev"])]
        ),
        .testTarget(
            name: "WOFF2Tests",
            dependencies: ["WOFF2"],
            path: "Tests",
            resources: [
                .copy("Test.bundle")
            ],
            swiftSettings: .upcomingFeatures
        ),
    ]
)

extension Array where Element == SwiftSetting {

    static var upcomingFeatures: [SwiftSetting] {
        [
            .enableUpcomingFeature("ExistentialAny"),
            .enableUpcomingFeature("InternalImportsByDefault"),
            .enableUpcomingFeature("MemberImportVisibility"),
            .swiftLanguageMode(.v6),
        ]
    }
}

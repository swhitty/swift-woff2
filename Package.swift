// swift-tools-version:6.2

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
    targets: [
        .target(
            name: "WOFF2",
            dependencies: [
                .target(name: "CZlib", condition: .when(platforms: [.linux])),
                .target(name: "CBrotli", condition: .when(platforms: [.linux])),
            ],
            path: "Sources",
            exclude: ["CBrotli", "CZlib"],
            swiftSettings: .upcomingFeatures + [
                .enableExperimentalFeature("Lifetimes")
            ]
        ),
        .systemLibrary(
            name: "CZlib",
            path: "Sources/CZlib",
            providers: [.apt(["zlib1g-dev"])]
        ),
        .systemLibrary(
            name: "CBrotli",
            path: "Sources/CBrotli",
            pkgConfig: "libbrotlidec",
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
            .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
            .enableUpcomingFeature("InferIsolatedConformances"),
            .enableUpcomingFeature("ImmutableWeakCaptures"),
            .swiftLanguageMode(.v6),
            .treatAllWarnings(as: .error),
        ]
    }
}

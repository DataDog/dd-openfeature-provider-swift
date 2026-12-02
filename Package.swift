// swift-tools-version: 5.9
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "DatadogOpenFeatureProvider",
    platforms: [
        .iOS(.v15),
        .macOS("12.6"),
        .watchOS(.v9),
        .tvOS(.v15),
        .visionOS(.v1),
    ],
    products: [
        .library(
            name: "DatadogOpenFeatureProvider",
            targets: ["DatadogOpenFeatureProvider"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/open-feature/swift-sdk.git", "0.3.1"..<"0.4.0"),
        // Temporary: the dd-sdk-ios branch with the internal API of `DatadogCoreProvider`, for dogfooding.
        // A dd-sdk-ios release must replace it before this merges.
        .package(url: "https://github.com/DataDog/dd-sdk-ios.git", branch: "david.ioinovitch/FFL-3700/core-provider-spi"),
    ],
    targets: [
        .target(
            name: "DatadogOpenFeatureProvider",
            dependencies: [
                .product(name: "DatadogFlags", package: "dd-sdk-ios"),
                .product(name: "OpenFeature", package: "swift-sdk"),
            ]
        ),
        .testTarget(
            name: "DatadogOpenFeatureProviderTests",
            dependencies: [
                "DatadogOpenFeatureProvider",
                .product(name: "DatadogCore", package: "dd-sdk-ios"),
                .product(name: "DatadogFlags", package: "dd-sdk-ios"),
                .product(name: "OpenFeature", package: "swift-sdk"),
            ]
        ),
    ]
)

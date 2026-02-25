// swift-tools-version: 6.2
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "pbxmerge",
    products: [
        .executable(name: "pbxmerge", targets: ["pbxmerge"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.7.0"),
        .package(url: "https://github.com/trickart/PBXProjKit.git", from: "1.0.0"),
    ],
    targets: [
        .executableTarget(
            name: "pbxmerge",
            dependencies: [
                "MergeKit",
                .product(name: "PBXProjKit", package: "PBXProjKit"),
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ]
        ),
        .target(
            name: "MergeKit",
            dependencies: [.product(name: "PBXProjKit", package: "PBXProjKit")]
        ),
        .testTarget(
            name: "MergeKitTests",
            dependencies: [
                "MergeKit",
                .product(name: "PBXProjKit", package:"PBXProjKit"),
            ],
            resources: [.copy("Fixtures")]
        ),
    ]
)

// swift-tools-version: 6.2
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "pbxmerge",
    products: [
        .executable(name: "pbxmerge", targets: ["pbxmerge"]),
        .library(name: "PBXProjKit", targets: ["PBXProjKit"]),
    ],
    targets: [
        .executableTarget(
            name: "pbxmerge",
            dependencies: ["PBXProjKit"]
        ),
        .target(
            name: "PBXProjKit"
        ),
        .testTarget(
            name: "PBXProjKitTests",
            dependencies: ["PBXProjKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)

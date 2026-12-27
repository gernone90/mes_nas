// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "nas_smb",
    platforms: [
        .iOS("15.0")
    ],
    products: [
        .library(name: "nas-smb", targets: ["nas_smb"])
    ],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework"),
        // Client SMB 2/3 (libsmb2) pour iOS. libsmb2 n'implémente pas SMB1.
        .package(url: "https://github.com/amosavian/AMSMB2.git", .upToNextMajor(from: "3.0.0")),
    ],
    targets: [
        .target(
            name: "nas_smb",
            dependencies: [
                .product(name: "FlutterFramework", package: "FlutterFramework"),
                .product(name: "AMSMB2", package: "AMSMB2"),
            ],
            resources: [
                .process("PrivacyInfo.xcprivacy"),
            ]
        )
    ]
)

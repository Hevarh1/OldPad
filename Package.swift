// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OldPad",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "OldPad", targets: ["OldPad"])
    ],
    targets: [
        .executableTarget(
            name: "OldPad",
            path: "Sources/OldPad",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreImage"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        ),
        .testTarget(
            name: "OldPadTests",
            dependencies: ["OldPad"],
            path: "Tests/OldPadTests",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)

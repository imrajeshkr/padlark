// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Padlark",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "CPrivate"),
        .target(name: "PadCore"),
        .executableTarget(name: "Padlark", dependencies: ["CPrivate", "PadCore"],
                          swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "PadCoreTests", dependencies: ["PadCore"]),
        .testTarget(name: "PadlarkTests", dependencies: ["Padlark", "PadCore"],
                    swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)

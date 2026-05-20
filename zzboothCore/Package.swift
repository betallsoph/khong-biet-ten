// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "zzboothCore",
    platforms: [
        .macOS(.v26),
        .iOS(.v26),
    ],
    products: [
        .library(
            name: "zzboothCore",
            targets: ["zzboothCore"]
        ),
    ],
    targets: [
        .target(
            name: "zzboothCore",
            exclude: ["Services/Filters.metal"],
            resources: [
                .process("Resources"),
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6),
                .defaultIsolation(MainActor.self),
            ]
        ),
    ]
)

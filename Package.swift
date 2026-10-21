// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Lister",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Lister", targets: ["Lister"]),
        .library(name: "ListerCore", targets: ["ListerCore"]),
    ],
    targets: [
        .target(
            name: "ListerCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "Lister",
            dependencies: ["ListerCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)

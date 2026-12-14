// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Hexonetes",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Hexonetes", targets: ["Hexonetes"]),
        .executable(name: "IconGen", targets: ["IconGen"]),
        .library(name: "HexoKit", targets: ["HexoKit"]),
        .library(name: "HexoArt", targets: ["HexoArt"]),
    ],
    dependencies: [
        .package(url: "https://github.com/jpsim/Yams.git", from: "6.2.0"),
    ],
    targets: [
        .target(
            name: "HexoKit",
            dependencies: [.product(name: "Yams", package: "Yams")]
        ),
        .target(name: "HexoArt"),
        .executableTarget(
            name: "Hexonetes",
            dependencies: ["HexoKit", "HexoArt", .product(name: "Yams", package: "Yams")],
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .executableTarget(name: "IconGen", dependencies: ["HexoArt"]),
        .testTarget(name: "HexoKitTests", dependencies: ["HexoKit"]),
    ]
)

// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "motu-volume-controller",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "MOTUProtocol", targets: ["MOTUProtocol"]),
        .library(name: "MOTUControl", targets: ["MOTUControl"]),
        .library(name: "MOTUTransport", targets: ["MOTUTransport"]),
        .library(name: "MOTULocalControl", targets: ["MOTULocalControl"]),
        .executable(name: "motu-probe", targets: ["motu-probe"]),
        .executable(name: "MOTUVolume", targets: ["MOTUVolumeApp"]),
        .executable(name: "motu-vol", targets: ["motu-vol"]),
    ],
    targets: [
        .target(name: "MOTUProtocol"),
        .target(name: "MOTUControl", dependencies: ["MOTUProtocol"]),
        .target(name: "MOTUTransport", dependencies: ["MOTUControl", "MOTUProtocol"]),
        /// CLI とアプリのあいだの Unix ドメインソケット。本体のコードには依存しない。
        .target(name: "MOTULocalControl"),
        .executableTarget(
            name: "MOTUVolumeApp", dependencies: ["MOTUProtocol", "MOTUControl", "MOTUTransport", "MOTULocalControl"]
        ),
        /// Raycast・ターミナル用の CLI。ソケットだけを使い、本体へは直接つながない。
        .executableTarget(name: "motu-vol", dependencies: ["MOTULocalControl"]),
        .executableTarget(name: "motu-probe", dependencies: ["MOTUProtocol", "MOTUControl", "MOTUTransport"]),
        .testTarget(name: "MOTUProtocolTests", dependencies: ["MOTUProtocol"]),
        .testTarget(name: "MOTUControlTests", dependencies: ["MOTUControl", "MOTUProtocol"]),
        .testTarget(name: "MOTULocalControlTests", dependencies: ["MOTULocalControl"]),
    ]
)

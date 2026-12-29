// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PSKit",
    platforms: [
        .macOS("26.0")
    ],
    products: [
        .library(name: "PSKit", targets: ["PSKit"])
    ],
    dependencies: [
        .package(url: "https://github.com/21-DOT-DEV/swift-secp256k1.git", exact: "0.9.2")
    ],
    targets: [
        .target(
            name: "PSKit",
            dependencies: [
                .product(name: "secp256k1", package: "swift-secp256k1")
            ],
            path: "Sources/PSKit"
        ),
        .testTarget(
            name: "PSKitTests",
            dependencies: ["PSKit"],
            path: "Tests/PSKitTests"
        )
    ]
)
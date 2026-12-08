// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GigaAMNative",
    platforms: [.macOS(.v15)],
    products: [.library(name: "GigaAMNative", targets: ["GigaAMNative"])],
    dependencies: [
        .package(url: "https://github.com/ml-explore/mlx-swift", exact: "0.31.4")
    ],
    targets: [
        .target(name: "GigaAMNative", dependencies: [
            .product(name: "MLX", package: "mlx-swift")
        ]),
        .testTarget(name: "GigaAMNativeTests", dependencies: ["GigaAMNative"],
                    resources: [.copy("Fixtures")])
    ]
)

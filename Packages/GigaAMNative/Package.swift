// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GigaAMNative",
    platforms: [.macOS(.v15)],
    products: [.library(name: "GigaAMNative", targets: ["GigaAMNative"])],
    dependencies: [
        // mlx-audio-swift v0.1.0 pins mlx-swift-lm 2.30.x, which requires MLX
        // 0.30.x. GigaAM passes its full inference suite on 0.30.6.
        .package(url: "https://github.com/ml-explore/mlx-swift", exact: "0.30.6")
    ],
    targets: [
        .target(name: "GigaAMNative", dependencies: [
            .product(name: "MLX", package: "mlx-swift")
        ]),
        .testTarget(name: "GigaAMNativeTests", dependencies: ["GigaAMNative"],
                    resources: [.copy("Fixtures")])
    ]
)

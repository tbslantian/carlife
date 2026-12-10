// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "CarLifeCore",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "CarLifeCore", targets: ["CarLifeCore"])],
    dependencies: [
        .package(url: "https://github.com/apple/swift-protobuf.git", exact: "1.28.2")
    ],
    targets: [
        .target(
            name: "CarLifeCore",
            dependencies: [.product(name: "SwiftProtobuf", package: "swift-protobuf")],
            exclude: ["carlife.proto"]
        ),
        .testTarget(name: "CarLifeCoreTests", dependencies: [
            "CarLifeCore", .product(name: "SwiftProtobuf", package: "swift-protobuf")
        ])
    ]
)

// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "TariffsTests",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(
            name: "t_tariffs",
            targets: ["TariffsTestFlows"]
        ),
    ],
    dependencies: [
        .package(path: ".."),
        .package(url: "https://github.com/swift-tooling/TestFlows.git", branch: "master"),
        .package(url: "https://github.com/lco-langs/Frame.git", branch: "master"),
        .package(url: "https://github.com/swift-lco/Readers.git", branch: "master"),
    ],
    targets: [
        .executableTarget(
            name: "TariffsTestFlows",
            dependencies: [
                .product(name: "Tariffs", package: "Tariffs"),
                .product(name: "TestFlows", package: "TestFlows"),
                .product(name: "Frame", package: "Frame"),
                .product(name: "Readers", package: "Readers"),
            ]
        ),
    ]
)

// swift-tools-version: 6.2

import PackageDescription

/// Price menus of any shape: options with sub-options, schedules that set the
/// slant (equal steps, fixed fee plus rate, quantity discount, equal ratios),
/// pins that solve or fit a schedule, the analysis and consistency checks of a
/// menu, and a sweep over its parameters. `TariffMenus` finds and reads menus
/// by name; `tariff` is the CLI.
let package = Package(
    name: "Tariffs",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(
            name: "Tariffs",
            targets: ["Tariffs"]
        ),
        .library(
            name: "TariffMenus",
            targets: ["TariffMenus"]
        ),
        .executable(
            name: "tariff",
            targets: ["TariffCLI"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/lco-langs/Frame.git", branch: "master"),
        .package(url: "https://github.com/swift-lco/Arguments.git", branch: "master"),
        .package(url: "https://github.com/swift-lco/Readers.git", branch: "master"),
        .package(url: "https://github.com/swift-lco/IO.git", branch: "master"),
    ],
    targets: [
        .target(
            name: "Tariffs"
        ),
        .target(
            name: "TariffMenus",
            dependencies: [
                "Tariffs",
                .product(name: "Frame", package: "Frame"),
                .product(name: "Roots", package: "Frame"),
                .product(name: "IO", package: "IO"),
                .product(name: "Readers", package: "Readers"),
            ]
        ),
        .executableTarget(
            name: "TariffCLI",
            dependencies: [
                "Tariffs",
                "TariffMenus",
                .product(name: "Arguments", package: "Arguments"),
            ]
        ),
    ]
)

for target in package.targets {
    switch target.type {
    case .regular, .executable, .test, .macro:
        var settings = target.swiftSettings ?? []
        settings.append(.treatAllWarnings(as: .error))
        target.swiftSettings = settings

    case .plugin, .system, .binary:
        break

    @unknown default:
        break
    }
}

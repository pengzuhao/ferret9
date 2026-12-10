// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Ferret9",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(name: "Ferret9Core", targets: ["Ferret9Core"]),
        .executable(name: "ferret9-service", targets: ["Ferret9Service"]),
        .executable(name: "ferret9-cli", targets: ["Ferret9CLI"]),
        .executable(name: "Ferret9", targets: ["Ferret9App"]),
    ],
    targets: [
        .target(
            name: "Ferret9Core",
            linkerSettings: [
                .linkedFramework("Foundation"),
                .linkedFramework("Security"),
            ]
        ),
        .executableTarget(
            name: "Ferret9Service",
            dependencies: ["Ferret9Core"],
            linkerSettings: [
                .linkedFramework("Foundation"),
                .linkedFramework("Security"),
            ]
        ),
        .executableTarget(
            name: "Ferret9CLI",
            dependencies: ["Ferret9Core"],
            linkerSettings: [
                .linkedFramework("Foundation"),
                .linkedFramework("Security"),
            ]
        ),
        .executableTarget(
            name: "Ferret9App",
            dependencies: ["Ferret9Core"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Foundation"),
                .linkedFramework("Security"),
            ]
        ),
        .testTarget(
            name: "Ferret9CoreTests",
            dependencies: ["Ferret9Core"]
        ),
    ]
)

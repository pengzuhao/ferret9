// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Ferret9",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(name: "Ferret9Core", targets: ["Ferret9Core"]),
        .executable(name: "ferret9d", targets: ["Ferret9Daemon"]),
        .executable(name: "ferret9", targets: ["Ferret9CLI"]),
        .executable(name: "Ferret9", targets: ["Ferret9App"]),
    ],
    targets: [
        .target(
            name: "Ferret9Core",
            linkerSettings: [
                .linkedFramework("CoreBluetooth"),
                .linkedFramework("CryptoKit"),
                .linkedFramework("Foundation"),
                .linkedFramework("IOBluetooth"),
                .linkedFramework("LocalAuthentication"),
                .linkedFramework("Security"),
            ]
        ),
        .executableTarget(
            name: "Ferret9Daemon",
            dependencies: ["Ferret9Core"],
            linkerSettings: [
                .linkedFramework("CoreBluetooth"),
                .linkedFramework("Foundation"),
                .linkedFramework("IOBluetooth"),
                .linkedFramework("LocalAuthentication"),
                .linkedFramework("Security"),
            ]
        ),
        .executableTarget(
            name: "Ferret9CLI",
            dependencies: ["Ferret9Core"],
            linkerSettings: [
                .linkedFramework("CoreBluetooth"),
                .linkedFramework("Foundation"),
                .linkedFramework("IOBluetooth"),
                .linkedFramework("Security"),
            ]
        ),
        .executableTarget(
            name: "Ferret9App",
            dependencies: ["Ferret9Core"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreBluetooth"),
                .linkedFramework("Foundation"),
                .linkedFramework("IOBluetooth"),
                .linkedFramework("LocalAuthentication"),
                .linkedFramework("Security"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("UniformTypeIdentifiers"),
            ]
        ),
        .testTarget(
            name: "Ferret9CoreTests",
            dependencies: ["Ferret9Core"]
        ),
    ]
)

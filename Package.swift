// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FTPApp",
    platforms: [.macOS("26.0")],
    products: [
        .executable(name: "FTPApp", targets: ["FTPApp"]),
        .executable(name: "FTPCheck", targets: ["FTPCheck"]),
    ],
    targets: [
        .target(name: "CCurl", linkerSettings: [.linkedLibrary("curl")]),
        .target(name: "FTPCore", dependencies: ["CCurl"]),
        .executableTarget(name: "FTPApp", dependencies: ["FTPCore"]),
        .executableTarget(name: "FTPCheck", dependencies: ["FTPCore"]),
    ],
    swiftLanguageModes: [.v5]
)

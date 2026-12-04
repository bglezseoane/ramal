// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Ramal",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Ramal", targets: ["Ramal"]),
        .library(name: "RamalCore", targets: ["RamalCore"]),
    ],
    targets: [
        .target(name: "RamalCore"),
        .executableTarget(name: "Ramal", dependencies: ["RamalCore"]),
        .testTarget(name: "RamalCoreTests", dependencies: ["RamalCore"]),
    ],
    swiftLanguageModes: [.v5]
)

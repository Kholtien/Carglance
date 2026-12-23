// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CarglanceCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "CarglanceCore", targets: ["CarglanceCore"])],
    targets: [
        .target(name: "CarglanceCore", resources: [.process("Resources")]),
        .testTarget(name: "CarglanceCoreTests", dependencies: ["CarglanceCore"])
    ]
)

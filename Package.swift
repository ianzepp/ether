// swift-tools-version: 5.10
import Foundation
import PackageDescription

let apple: Package.Dependency = ProcessInfo.processInfo.environment["FABER_APPLE_PATH"].map {
    .package(name: "apple", path: $0)
} ?? .package(
    url: "https://github.com/faberlang/apple.git",
    revision: "af66047aeea733c2c4b7952a1b758966ce3b0e19"
)
let package = Package(
    name: "Ether",
    platforms: [.macOS("15.0")],
    dependencies: [apple],
    targets: [
        .target(name: "RadioDSP", dependencies: [.product(name: "FaberRuntime", package: "apple")]),
        .executableTarget(name: "Ether", dependencies: ["RadioDSP", .product(name: "FaberRuntime", package: "apple")]),
        .testTarget(name: "EtherTests", dependencies: ["Ether", "RadioDSP"], path: "Tests")
    ]
)

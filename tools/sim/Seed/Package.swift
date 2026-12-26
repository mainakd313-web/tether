// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Seed",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../../../ios/Fit3Kit")],
    targets: [.executableTarget(name: "Seed", dependencies: ["Fit3Kit"])]
)

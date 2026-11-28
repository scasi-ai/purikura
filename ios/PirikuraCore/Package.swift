// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PirikuraCore",
    platforms: [.iOS(.v17)],
    products: [.library(name: "PirikuraCore", targets: ["PirikuraCore"])],
    targets: [
        .target(name: "PirikuraCore"),
        .testTarget(name: "PirikuraCoreTests", dependencies: ["PirikuraCore"]),
    ]
)

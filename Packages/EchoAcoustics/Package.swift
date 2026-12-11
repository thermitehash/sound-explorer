// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "EchoAcoustics",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "EchoAcoustics", targets: ["EchoAcoustics"]),
        .executable(name: "echo-render", targets: ["EchoRender"]),
    ],
    targets: [
        .target(
            name: "EchoAcoustics",
            swiftSettings: [.unsafeFlags(["-Ounchecked"], .when(configuration: .release))]
        ),
        .executableTarget(name: "EchoRender", dependencies: ["EchoAcoustics"]),
        .testTarget(name: "EchoAcousticsTests", dependencies: ["EchoAcoustics"]),
    ]
)

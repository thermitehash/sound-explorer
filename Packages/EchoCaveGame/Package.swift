// swift-tools-version:5.9
// Pure-Swift game logic for Echo Cave: level, progression, input math and the
// Joy-Con 2 report parser. No UIKit/AVFoundation here, so `swift test` runs on a Mac.
import PackageDescription

let package = Package(
    name: "EchoCaveGame",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "EchoCaveGame", targets: ["EchoCaveGame"]),
    ],
    targets: [
        .target(name: "EchoCaveGame"),
        .testTarget(name: "EchoCaveGameTests", dependencies: ["EchoCaveGame"]),
    ]
)

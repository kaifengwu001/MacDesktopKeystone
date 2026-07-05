// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "KeystoneProjector",
    platforms: [
        .macOS(.v13)
    ],
    targets: [
        .executableTarget(
            name: "KeystoneProjector",
            path: "Sources/KeystoneProjector"
        )
    ]
)

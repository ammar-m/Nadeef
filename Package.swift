// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Nadeef",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Nadeef", path: "Sources/Nadeef")
    ]
)

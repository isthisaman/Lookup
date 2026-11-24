// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Lookup",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Lookup", path: "Sources/Lookup")
    ]
)

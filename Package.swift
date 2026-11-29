// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Lookup",
    platforms: [.macOS(.v14)],
    targets: [
        // SwiftMath (MIT), a copy for typesetting LaTeX math: see Sources/SwiftMath/LOOKUP.md. Swift 5 language mode,
        // as its code predates Swift 6's checks.
        .target(name: "SwiftMath", path: "Sources/SwiftMath", exclude: ["LICENSE", "LOOKUP.md"],
                swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "Lookup", dependencies: ["SwiftMath"], path: "Sources/Lookup"),
    ]
)

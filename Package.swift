// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Lookup",
    platforms: [.macOS(.v14)],
    dependencies: [
        // Sparkle (MIT): checking for and installing new versions. A prebuilt framework, pinned; only main.swift
        // imports it (see Updates.swift), and build.sh puts it in Lookup.app/Contents/Frameworks.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1"),
    ],
    targets: [
        // SwiftMath (MIT), a copy for typesetting LaTeX math: see Sources/SwiftMath/LOOKUP.md. Swift 5 language mode,
        // as its code predates Swift 6's checks.
        .target(name: "SwiftMath", path: "Sources/SwiftMath", exclude: ["LICENSE", "LOOKUP.md"],
                swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "Lookup", dependencies: ["SwiftMath", .product(name: "Sparkle", package: "Sparkle")],
                          path: "Sources/Lookup",
                          // Where Sparkle.framework sits in the app bundle.
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
    ]
)

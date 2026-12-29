// swift-tools-version:6.0
// Package.swift tells Swift Package Manager what to build.
// One executable target. Its only outside package is Sparkle (MIT), which
// checks for new versions of the app, as Clearcopy does (see docs/decisions.md).
import PackageDescription

let package = Package(
    name: "Channelwrite",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1"),
    ],
    targets: [
        .executableTarget(
            name: "Channelwrite",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/D75Access"
        )
    ]
)

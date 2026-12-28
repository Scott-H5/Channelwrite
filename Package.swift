// swift-tools-version:6.0
// Package.swift tells Swift Package Manager what to build.
// One executable target, no outside dependencies (see CLAUDE.md).
import PackageDescription

let package = Package(
    name: "D75Access",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "D75Access",
            path: "Sources/D75Access"
        )
    ]
)

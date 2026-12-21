// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ClaudeSessionSwitcher",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "ClaudeSessionSwitcher", path: "Sources/ClaudeSessionSwitcher")
    ]
)

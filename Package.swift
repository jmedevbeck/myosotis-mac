// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Myosotis",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "Myosotis",
            path: "Sources/Myosotis"
        )
    ]
)

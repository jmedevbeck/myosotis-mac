// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Rosace",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "Rosace",
            path: "Sources/Rosace"
        )
    ]
)

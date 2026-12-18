// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Hangar",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "Hangar", path: "Sources/Hangar",
                          swiftSettings: [.swiftLanguageMode(.v5)])
    ]
)

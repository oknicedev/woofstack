// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "WoofStack",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "WoofStack", targets: ["WoofStack"]),
    ],
    targets: [
        .executableTarget(
            name: "WoofStack",
            path: "Sources/WoofStack",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
    ],
    swiftLanguageModes: [.v5]
)

// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AIDaily",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "AIDaily", targets: ["AIDaily"])
    ],
    targets: [
        .executableTarget(
            name: "AIDaily",
            path: "Sources/AIDaily"
        )
    ]
)

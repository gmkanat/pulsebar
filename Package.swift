// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "FitbitHR",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "FitbitHR", targets: ["FitbitHR"])
    ],
    targets: [
        .executableTarget(
            name: "FitbitHR",
            path: "Sources/FitbitHR"
        )
    ]
)

// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "CaptureOnly",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "CaptureOnly",
            path: "Sources/CaptureOnly"
        ),
        .testTarget(
            name: "CaptureOnlyTests",
            dependencies: ["CaptureOnly"],
            path: "Tests/CaptureOnlyTests"
        ),
    ]
)

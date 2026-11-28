// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "CaptureDocuments",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "CaptureDocuments",
            path: "Sources/CaptureDocuments"
        ),
        .testTarget(name: "CaptureDocumentsTests", dependencies: ["CaptureDocuments"])
    ]
)

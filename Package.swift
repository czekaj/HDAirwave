// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HDAirwave",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "HDAirwave", targets: ["HDAirwave"])],
    targets: [
        .target(name: "HDAirwaveCore"),
        .target(name: "VLCBridge", publicHeadersPath: "include"),
        .executableTarget(name: "HDAirwave", dependencies: ["HDAirwaveCore", "VLCBridge"]),
        .testTarget(name: "HDAirwaveCoreTests", dependencies: ["HDAirwaveCore"])
    ],
    swiftLanguageModes: [.v5]
)

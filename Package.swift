// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Airwave",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Airwave", targets: ["Airwave"])],
    targets: [
        .target(name: "AirwaveCore"),
        .target(name: "VLCBridge", publicHeadersPath: "include"),
        .executableTarget(name: "Airwave", dependencies: ["AirwaveCore", "VLCBridge"],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks/VLC/lib"])]),
        .testTarget(name: "AirwaveCoreTests", dependencies: ["AirwaveCore"])
    ],
    swiftLanguageModes: [.v5]
)

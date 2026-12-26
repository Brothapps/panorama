// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Panorama",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "CScan", cSettings: [.unsafeFlags(["-O3"])]),
        .executableTarget(
            name: "Panorama",
            dependencies: ["CScan"],
            exclude: ["Resources"],
            swiftSettings: [.unsafeFlags(["-O"])]
        ),
    ]
)

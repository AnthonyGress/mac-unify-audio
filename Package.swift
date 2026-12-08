// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "UnifyAudio",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1"),
    ],
    targets: [
        .target(name: "UnifyAudioCore"),
        .executableTarget(
            name: "UnifyAudio",
            dependencies: ["UnifyAudioCore", .product(name: "Sparkle", package: "Sparkle")],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(name: "UnifyAudioCoreTests", dependencies: ["UnifyAudioCore"]),
    ]
)

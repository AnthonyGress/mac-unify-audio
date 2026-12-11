// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "UnifyAudio",
    platforms: [.macOS(.v26)],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1"),
    ],
    targets: [
        .target(name: "UnifyAudioCore", dependencies: ["EverywhereProtocol"]),
        // Scripts/build-driver.sh compiles this into the sound driver too.
        .target(name: "EverywhereProtocol"),
        // AVKit has the list of speakers, which is only looked up at runtime.
        .target(name: "AirPlayRouting", linkerSettings: [.linkedFramework("AVKit")]),
        .target(
            name: "UnifyAudioEverywhere",
            dependencies: ["AirPlayRouting", "EverywhereProtocol", "UnifyAudioCore"]
        ),
        .executableTarget(
            name: "UnifyAudio",
            dependencies: [
                "UnifyAudioCore", "UnifyAudioEverywhere", .product(name: "Sparkle", package: "Sparkle"),
            ],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(name: "UnifyAudioCoreTests", dependencies: ["UnifyAudioCore"]),
        .testTarget(name: "UnifyAudioEverywhereTests", dependencies: ["UnifyAudioEverywhere", "EverywhereProtocol"]),
    ]
)

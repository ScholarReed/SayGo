// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SayGo",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "SayGo", targets: ["SayGo"]),
        .executable(name: "saygoctl", targets: ["SayGoCLI"]),
    ],
    targets: [
        .binaryTarget(
            name: "Sparkle",
            url: "https://github.com/sparkle-project/Sparkle/releases/download/2.11.0/Sparkle-for-Swift-Package-Manager.zip",
            checksum: "f5328479d1cc4474e22ee872b4bba05f1db736490aedf9edfa50cf07f98a6c15"),
        .binaryTarget(
            name: "whisper",
            url: "https://github.com/ggml-org/whisper.cpp/releases/download/b5907/whisper-b5907-xcframework.zip",
            checksum: "2482ad38f3c8f25a0521d284c9ad3e5838aaa812f57c936f32624b9b7b1bc36c"),
        .systemLibrary(name: "CZlib"),
        .target(name: "SayGoLink"),
        .executableTarget(name: "SayGoCLI", dependencies: ["SayGoLink"]),
        .target(name: "SayGoCore", dependencies: ["CZlib", "whisper"], resources: [.copy("Models")]),
        .executableTarget(
            name: "SayGo", dependencies: ["SayGoCore", "SayGoLink", "Sparkle"],
            resources: [.copy("Brand"), .copy("Licenses")],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .testTarget(name: "SayGoTests", dependencies: ["SayGo", "SayGoCore", "SayGoLink"]),
    ]
)

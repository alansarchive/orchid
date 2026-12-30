// swift-tools-version: 6.2
import PackageDescription

// Turns speech into words on this Mac. FluidAudio runs NVIDIA's Parakeet, the same model Seneca listens with, on the Neural Engine.
let package = Package(
    name: "Hearing",
    platforms: [.macOS(.v15)],
    products: [.library(name: "Hearing", targets: ["Hearing"])],
    dependencies: [
        // Without its voices and speaker parts, which Orchid doesn't use.
        .package(url: "https://github.com/FluidInference/FluidAudio", exact: "0.18.8", traits: []),
    ],
    targets: [
        .target(name: "Hearing", dependencies: [.product(name: "FluidAudio", package: "FluidAudio")]),
        // Tries it on a sound file: `swift run -c release hear file.wav`.
        .executableTarget(name: "hear", dependencies: ["Hearing"]),
    ]
)

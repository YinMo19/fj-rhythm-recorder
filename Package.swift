// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "FJRhythmRecorder",
    platforms: [.macOS(.v13)],
    products: [.executable(name: "FJRecorder", targets: ["FJRecorder"])],
    targets: [
        .executableTarget(name: "FJRecorder"),
        .testTarget(name: "FJRecorderTests", dependencies: ["FJRecorder"], resources: [.copy("Fixtures/seek-cue.ogg")])
    ]
)

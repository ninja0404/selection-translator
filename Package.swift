// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Huayi",
    platforms: [.macOS(.v26)],
    targets: [
        .binaryTarget(
            name: "llama",
            url: "https://github.com/ggml-org/llama.cpp/releases/download/b13721/llama-b13721-xcframework.zip",
            checksum: "3028175c92adbabddf5838077d7ae15b2b970dbab0a6e6fc2aead3c74c92a4cf"
        ),
        .executableTarget(name: "Huayi", dependencies: ["llama"]),
        .executableTarget(name: "ReadingFixture", path: "Tests/ReadingFixture"),
        .testTarget(name: "HuayiTests", dependencies: ["Huayi", "ReadingFixture"])
    ]
)

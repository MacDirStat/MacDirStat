// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MacDirStat",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "MacDirStat", targets: ["DirStatMac"]),
        .executable(name: "RuntimeProbe", targets: ["RuntimeProbe"])
    ],
    targets: [
        .target(name: "CMacScan", publicHeadersPath: "include"),
        .target(name: "DirStatCore", dependencies: ["CMacScan"]),
        .executableTarget(name: "DirStatMac", dependencies: ["DirStatCore", "Sparkle"], linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .binaryTarget(name: "Sparkle", url: "https://github.com/sparkle-project/Sparkle/releases/download/2.10.1/Sparkle-for-Swift-Package-Manager.zip", checksum: "4c2e48a3e50ebcc2c88a58a4c7264a1a99c3c31857ce754357afb9cdb323022a"),
        .executableTarget(
            name: "RegressionChecks",
            dependencies: ["DirStatCore", "CMacScan"],
            path: "Tests/RegressionChecks"
        ),
        .executableTarget(
            name: "RuntimeProbe",
            dependencies: ["DirStatCore"],
            path: "Tests/RuntimeProbe"
        ),
        .executableTarget(
            name: "ScanBench",
            dependencies: ["DirStatCore"],
            path: "Benchmarks/Scan"
        ),
        .executableTarget(
            name: "TreemapBench",
            dependencies: ["DirStatCore"],
            path: "Benchmarks/Treemap"
        ),
        .executableTarget(
            name: "SearchBench",
            dependencies: ["DirStatCore"],
            path: "Benchmarks/Search"
        ),
        .testTarget(name: "DirStatCoreTests", dependencies: ["DirStatCore"])
    ]
)

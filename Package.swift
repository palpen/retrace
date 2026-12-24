// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Retrace",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Retrace", targets: ["Retrace"]),
        .executable(name: "RetraceBench", targets: ["RetraceBench"])
    ],
    targets: [
        .binaryTarget(name: "SQLCipher", path: "Vendor/SQLCipher.xcframework"),
        .target(name: "RetraceCore", dependencies: ["SQLCipher"],
                cSettings: [.define("SQLITE_HAS_CODEC")]),
        .executableTarget(name: "Retrace", dependencies: ["RetraceCore"],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .executableTarget(name: "RetraceBench", dependencies: ["RetraceCore"]),
        .testTarget(name: "RetraceCoreTests", dependencies: ["RetraceCore"])
    ]
)

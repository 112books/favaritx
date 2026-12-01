// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Favaritx",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "favaritx-dnsd", targets: ["favaritx-dnsd"]),
        .executable(name: "Favaritx", targets: ["FavaritxApp"]),
    ],
    targets: [
        .target(name: "FavaritxCore", swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "favaritx-dnsd", dependencies: ["FavaritxCore"],
                          swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "FavaritxApp", dependencies: ["FavaritxCore"],
                          swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "FavaritxCoreTests", dependencies: ["FavaritxCore"],
                    swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)

// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "FontManager",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "FontManagerApp", targets: ["FontManagerApp"]),
        .executable(name: "fontctl", targets: ["fontctl"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.0.0"),
    ],
    targets: [
        .target(name: "FontLibrary"),
        .target(name: "FontStore", dependencies: ["FontLibrary", .product(name: "GRDB", package: "GRDB.swift")]),
        .target(name: "FontActivation", dependencies: ["FontLibrary"]),
        .target(name: "FontPreview", dependencies: ["FontLibrary"]),
        .target(name: "FontManagerCore", dependencies: ["FontLibrary", "FontStore", "FontActivation", "FontPreview"]),
        .executableTarget(name: "fontctl", dependencies: ["FontManagerCore"]),
        .executableTarget(name: "FontManagerApp", dependencies: ["FontManagerCore"]),
        .testTarget(name: "FontManagerTests", dependencies: ["FontManagerCore"]),
    ]
)

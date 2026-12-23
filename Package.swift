// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "FontManager",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "FontManagerApp", targets: ["FontManagerApp"]),
        .executable(name: "fontctl", targets: ["fontctl"]),
        .executable(name: "fontmanager-mcp", targets: ["fontmanager-mcp"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.0.0"),
        // Offizielles MCP-SDK, nur für das kleine Hilfsprogramm; genau diese Version ist ohne Xcode getestet (S11)
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", exact: "0.12.1"),
    ],
    targets: [
        .target(name: "FontLibrary"),
        .target(name: "FontAnalysis"),
        .target(name: "FontStore", dependencies: ["FontLibrary", "FontAnalysis", .product(name: "GRDB", package: "GRDB.swift")]),
        .target(name: "FontActivation", dependencies: ["FontLibrary"]),
        .target(name: "FontPreview", dependencies: ["FontLibrary"]),
        .target(name: "FontBridge"),
        .target(name: "FontSources"),
        .target(name: "FontIntegrations"),
        .target(name: "FontManagerCore", dependencies: ["FontLibrary", "FontAnalysis", "FontStore", "FontActivation", "FontPreview", "FontBridge", "FontSources", "FontIntegrations"]),
        .executableTarget(name: "fontmanager-mcp", dependencies: ["FontBridge", .product(name: "MCP", package: "swift-sdk")]),
        .executableTarget(name: "fontctl", dependencies: ["FontManagerCore"]),
        .executableTarget(name: "FontManagerApp", dependencies: ["FontManagerCore"]),
        .testTarget(name: "FontManagerTests", dependencies: ["FontManagerCore", "FontAnalysis", "FontBridge", "FontSources", "FontIntegrations", "fontmanager-mcp"]),
    ]
)

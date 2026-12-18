// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "apple-safari-mcp",
    platforms: [.macOS("27.0")],
    targets: [
        .target(name: "SafariMCPCore"),
        .executableTarget(
            name: "apple-safari-mcp",
            dependencies: ["SafariMCPCore"],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Resources/Info.plist",
                ])
            ]
        ),
        .testTarget(name: "SafariMCPCoreTests", dependencies: ["SafariMCPCore"]),
    ]
)

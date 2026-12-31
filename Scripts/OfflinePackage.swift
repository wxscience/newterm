// swift-tools-version: 6.2
// The release source archive contains the macOS library and its build plugin.
// Use the same targets without resolving any remote packages or writing to the lockfile.
import PackageDescription

let package = Package(
    name: "NewTerm",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "NewTerm", dependencies: ["SwiftTerm"],
            swiftSettings: [.swiftLanguageMode(.v5)]),
        .target(
            name: "SwiftTerm",
            exclude: ["Mac/README.md", "Apple/Metal/Shaders.metal"],
            plugins: [.plugin(name: "SwiftTermBuildInfoPlugin")]),
        .executableTarget(name: "SwiftTermBuildInfoGenerator"),
        .plugin(
            name: "SwiftTermBuildInfoPlugin", capability: .buildTool(),
            dependencies: ["SwiftTermBuildInfoGenerator"]),
    ]
)

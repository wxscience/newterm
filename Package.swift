// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "NewTerm",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", exact: "1.99.6")
    ],
    targets: [
        .executableTarget(name: "NewTerm", dependencies: ["SwiftTerm"]),
        .testTarget(name: "NewTermTests", dependencies: ["NewTerm"])
    ],
    swiftLanguageModes: [.v5]
)

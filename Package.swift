// swift-tools-version: 6.2
import PackageDescription

var products: [Product] = [
    .library(name: "XTypeCore", targets: ["XTypeCore"]),
    .executable(name: "xtype", targets: ["XTypeCLI"]),
]
var targets: [Target] = [
    .systemLibrary(name: "CZlib"),
    .target(name: "XTypeCore", dependencies: ["CZlib"]),
    .executableTarget(name: "XTypeCLI", dependencies: ["XTypeCore"]),
    .testTarget(name: "XTypeCoreTests", dependencies: ["XTypeCore"]),
]
#if os(macOS)
products.append(.executable(name: "XTypeApp", targets: ["XTypeApp"]))
targets.append(.executableTarget(name: "XTypeApp", dependencies: ["XTypeCore"]))
targets.append(.testTarget(name: "XTypeAppTests", dependencies: ["XTypeApp", "XTypeCore"]))
#endif

let package = Package(
    name: "XType",
    platforms: [.macOS("26.0")],
    products: products,
    targets: targets,
    swiftLanguageModes: [.v5]
)

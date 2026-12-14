// swift-tools-version: 6.4
import PackageDescription

// Select a single bindings provider for the entire application graph.
let fromSource = Context.environment["SWIFTGODOT_FROM_SOURCE"] == "1"

let package = Package(
    name: "SwiftGodotKit",
    platforms: [.iOS(.v17)],
    products: [.library(name: "SwiftGodotKit", targets: ["SwiftGodotKit"])],
    dependencies: [
        fromSource
            ? .package(path: "../SwiftGodot")
            : .package(url: "https://github.com/migueldeicaza/SwiftGodotBinary", exact: "0.99.2")
    ],
    targets: [
        .target(
            name: "SwiftGodotKit",
            dependencies: [
                .product(name: "SwiftGodot", package: fromSource ? "SwiftGodot" : "SwiftGodotBinary"),
                "libgodot", "apple_plugin_stubs", "ios_libgodot"
            ],
            swiftSettings: [
                .treatAllWarnings(as: .error)
            ]
        ),
        .target(
            name: "apple_plugin_stubs",
            publicHeadersPath: "include",
            cxxSettings: [.treatAllWarnings(as: .error)]
        ),
        .testTarget(
            name: "SwiftGodotKitTests",
            dependencies: ["SwiftGodotKit"],
            swiftSettings: [.treatAllWarnings(as: .error)]
        ),
        .systemLibrary(name: "libgodot"),
        .binaryTarget(name: "ios_libgodot", path: "libgodot.xcframework")
    ],
    swiftLanguageModes: [.v6]
)

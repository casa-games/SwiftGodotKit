// swift-tools-version: 6.4.4
import PackageDescription

let package = Package(
    name: "SwiftGodotKit",
    platforms: [.iOS("27.3")],
    products: [.library(name: "SwiftGodotKit", targets: ["SwiftGodotKit"])],
    dependencies: [.package(path: "../SwiftGodot")],
    targets: [
        .target(
            name: "SwiftGodotKit",
            dependencies: [
                .product(name: "SwiftGodot", package: "SwiftGodot"),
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

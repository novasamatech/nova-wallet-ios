// swift-tools-version: 5.9

import CompilerPluginSupport
import PackageDescription

let package = Package(
    name: "NovaModuleSeam",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "NovaModuleSeam", targets: ["NovaModuleSeam"])
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-syntax", exact: "601.0.1")
    ],
    targets: [
        .macro(
            name: "NovaModuleSeamMacros",
            dependencies: [
                .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
                .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
                .product(name: "SwiftDiagnostics", package: "swift-syntax")
            ]
        ),
        .target(
            name: "NovaModuleSeam",
            dependencies: ["NovaModuleSeamMacros"]
        ),
        .testTarget(
            name: "NovaModuleSeamTests",
            dependencies: [
                "NovaModuleSeam",
                "NovaModuleSeamMacros",
                .product(name: "SwiftSyntaxMacrosTestSupport", package: "swift-syntax")
            ]
        )
    ],
    swiftLanguageVersions: [.v5]
)

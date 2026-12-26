// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ScholarLens",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "ScholarLens", targets: ["ScholarLens"])],
    dependencies: [
        .package(url: "https://github.com/weichsel/ZIPFoundation", from: "0.9.19"),
        .package(url: "https://github.com/swiftlang/swift-markdown", from: "0.6.0"),
        .package(url: "https://github.com/mgriebling/SwiftMath", from: "1.7.0"),
        // Astryx's theme values. It sits inside a larger repository, so SwiftPM cannot fetch it. See its VENDOR.md.
        .package(name: "Astryx", path: "Vendor/Astryx"),
    ],
    targets: [
        // Models and services. No views.
        .target(
            name: "ScholarCore",
            dependencies: [.product(name: "ZIPFoundation", package: "ZIPFoundation")],
            resources: [.copy("Resources")]
        ),
        // SwiftUI and AppKit views, plus the app model.
        .target(
            name: "ScholarUI",
            dependencies: [
                "ScholarCore",
                .product(name: "Markdown", package: "swift-markdown"),
                .product(name: "SwiftMath", package: "SwiftMath"),
                .product(name: "Astryx", package: "Astryx"),
            ],
            resources: [.copy("Resources/Fonts")]
        ),
        .executableTarget(name: "ScholarLens", dependencies: ["ScholarCore", "ScholarUI"]),
        .testTarget(name: "ScholarCoreTests", dependencies: ["ScholarCore"]),
        .testTarget(name: "ScholarUITests", dependencies: ["ScholarUI"]),
    ]
)

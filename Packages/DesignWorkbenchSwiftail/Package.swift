// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DesignWorkbenchSwiftail",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "design-workbench-swiftail", targets: ["DesignWorkbenchSwiftail"]),
    ],
    dependencies: [
        .package(url: "https://github.com/oozoofrog/Swiftail.git", .upToNextMinor(from: "0.1.3")),
    ],
    targets: [
        .executableTarget(
            name: "DesignWorkbenchSwiftail",
            dependencies: [
                .product(name: "Swiftail", package: "Swiftail"),
                .product(name: "SwiftailBase", package: "Swiftail"),
                .product(name: "SwiftailCertificates", package: "Swiftail"),
                .product(name: "SwiftailLoopback", package: "Swiftail"),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)

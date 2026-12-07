// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DesignWorkbench",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        .library(name: "DesignWorkbenchCore", targets: ["DesignWorkbenchCore"]),
        .executable(name: "design-workbench", targets: ["DesignWorkbenchCLI"]),
    ],
    targets: [
        .target(name: "DesignWorkbenchCore"),
        .executableTarget(
            name: "DesignWorkbenchCLI",
            dependencies: ["DesignWorkbenchCore"]
        ),
        .testTarget(
            name: "DesignWorkbenchCoreTests",
            dependencies: ["DesignWorkbenchCore"]
        ),
    ],
    swiftLanguageModes: [.v6]
)

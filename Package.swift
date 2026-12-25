// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RecompStudioCore",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "RecompStudioCore", targets: ["RecompStudioCore"])
    ],
    targets: [
        .target(
            name: "RecompStudioCore",
            path: "RecompStudio",
            exclude: ["App", "Info.plist", "Resources", "ViewModels", "Views", "XRecomp360.entitlements"],
            sources: ["Models", "Services"],
            resources: [.copy("SDKData")],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .testTarget(
            name: "RecompStudioCoreTests",
            dependencies: ["RecompStudioCore"],
            path: "Tests/RecompStudioCoreTests"
        ),
    ],
    swiftLanguageModes: [.v6]
)

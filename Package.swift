// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "XRecomp360Core",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "XRecomp360Core", targets: ["XRecomp360Core"])
    ],
    targets: [
        .target(
            name: "XRecomp360Core",
            path: "XRecomp360",
            exclude: ["App", "Info.plist", "Resources", "ViewModels", "Views", "XRecomp360.entitlements"],
            sources: ["Models", "Services"],
            resources: [.copy("SDKData")],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .testTarget(
            name: "XRecomp360CoreTests",
            dependencies: ["XRecomp360Core"],
            path: "Tests/XRecomp360CoreTests"
        ),
    ],
    swiftLanguageModes: [.v6]
)

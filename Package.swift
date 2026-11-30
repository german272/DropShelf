// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "DropShelf",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "DropShelf",
            path: "Sources/DropShelf",
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedFramework("Quartz"),
                .linkedFramework("QuickLookThumbnailing"),
                .linkedFramework("ServiceManagement"),
            ]
        )
    ]
)

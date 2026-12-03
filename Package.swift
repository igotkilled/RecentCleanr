// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "RecentCleanr",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "RecentCleanr", targets: ["RecentCleanr"])
    ],
    targets: [
        .executableTarget(
            name: "RecentCleanr",
            path: "Sources/RecentCleanr",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreServices"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("UserNotifications")
            ]
        )
    ]
)

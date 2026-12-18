// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ClashVergeHUD",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .executable(name: "ClashVergeHUD", targets: ["ClashVergeHUD"])
    ],
    targets: [
        .executableTarget(
            name: "ClashVergeHUD",
            path: "Sources/ClashVergeHUD",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Carbon"),
                .linkedFramework("Network"),
                .linkedFramework("UserNotifications"),
                .linkedFramework("JavaScriptCore"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .testTarget(
            name: "ClashVergeHUDTests",
            dependencies: ["ClashVergeHUD"],
            path: "Tests/ClashVergeHUDTests"
        )
    ]
)

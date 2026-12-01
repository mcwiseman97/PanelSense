// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PanelSense",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "PanelSense",
            path: "Sources/PanelSense",
            linkerSettings: [
                .linkedFramework("Carbon"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
            ]
        )
    ]
)

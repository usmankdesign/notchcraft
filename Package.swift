// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Notchcraft",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Notchcraft", targets: ["Notchcraft"])
    ],
    targets: [
        .executableTarget(
            name: "Notchcraft",
            path: "Sources/Notchcraft",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("IOKit"),
                .linkedFramework("PDFKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("EventKit"),
                .linkedFramework("Network"),
                .linkedFramework("Quartz"),
                .linkedFramework("ServiceManagement")
            ]
        )
    ]
)

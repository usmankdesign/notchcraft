// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MacIsland",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "MacIsland", targets: ["MacIsland"]),
        // Loaded by /usr/bin/perl to read Now Playing from every app (see MediaRemoteBridge.m).
        .library(name: "MediaRemoteBridge", type: .dynamic, targets: ["MediaRemoteBridge"])
    ],
    targets: [
        .executableTarget(
            name: "MacIsland",
            path: "Sources/MacIsland",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("CoreMediaIO"),
                .linkedFramework("AudioToolbox"),
                .linkedFramework("IOKit"),
                .linkedFramework("IOBluetooth"),
                .linkedLibrary("sqlite3"),
                .linkedFramework("PDFKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("EventKit"),
                .linkedFramework("Network"),
                .linkedFramework("Quartz"),
                .linkedFramework("ServiceManagement")
            ]
        ),
        .target(
            name: "MediaRemoteBridge",
            path: "Sources/MediaRemoteBridge",
            cSettings: [.unsafeFlags(["-fobjc-arc"])],
            linkerSettings: [.linkedFramework("Foundation")]
        )
    ]
)

// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Notchcraft",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Notchcraft", targets: ["Notchcraft"]),
        // Loaded by /usr/bin/perl to read Now Playing from every app (see MediaRemoteBridge.m).
        .library(name: "MediaRemoteBridge", type: .dynamic, targets: ["MediaRemoteBridge"])
    ],
    targets: [
        .executableTarget(
            name: "Notchcraft",
            path: "Sources/Notchcraft",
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

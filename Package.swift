// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Lintel",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Lintel", targets: ["Lintel"])
    ],
    targets: [
        .executableTarget(
            name: "Lintel",
            path: "Sources/Lintel",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("EventKit"),
                .linkedFramework("Network"),
                .linkedFramework("Quartz"),
                .linkedFramework("ServiceManagement")
            ]
        )
    ]
)

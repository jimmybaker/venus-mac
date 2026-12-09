// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "VenusMac",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "VenusMac", targets: ["VenusMac"]),
        .executable(name: "venusctl", targets: ["venusctl"]),
    ],
    targets: [
        // Protocol encoding/decoding and the IOKit HID transport.
        .target(name: "VenusKit", linkerSettings: [.linkedFramework("IOKit")]),
        // SwiftUI configuration app.
        .executableTarget(name: "VenusMac", dependencies: ["VenusKit"]),
        // Command-line tool for diagnostics and scripting.
        .executableTarget(name: "venusctl", dependencies: ["VenusKit"]),
        .testTarget(name: "VenusKitTests", dependencies: ["VenusKit"]),
    ]
)

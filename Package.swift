// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "MoleGUI",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "MoleGUI",
            path: "Sources/MoleGUI"
        ),
        .testTarget(
            name: "MoleGUITests",
            dependencies: ["MoleGUI"],
            path: "Tests/MoleGUITests",
            // Command Line Tools ship the Swift Testing macro plugin here but SwiftPM does not pass it.
            swiftSettings: [.unsafeFlags(["-plugin-path", "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing"])]
        ),
    ]
)

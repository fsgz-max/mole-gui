// swift-tools-version:5.10
import PackageDescription
import Foundation

// Command Line Tools ship the Swift Testing macro plugin here but SwiftPM does not pass it.
// Xcode (and the GitHub build, where CI is set) finds it on its own.
let cltTesting = "/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing"
let testSettings: [SwiftSetting] = ProcessInfo.processInfo.environment["CI"] == nil && FileManager.default.fileExists(atPath: cltTesting)
    ? [.unsafeFlags(["-plugin-path", cltTesting])]
    : []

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
            swiftSettings: testSettings
        ),
    ]
)

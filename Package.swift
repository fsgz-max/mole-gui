// swift-tools-version:6.0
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
        // Everything: screens, models, monitor, menu bar.
        .target(
            name: "MoleKit",
            path: "Sources/MoleKit"
        ),
        // The window app.
        .executableTarget(
            name: "MoleGUI",
            dependencies: ["MoleKit"],
            path: "Sources/MoleGUI"
        ),
        // The menu-bar agent inside the app bundle (Contents/Library/LoginItems).
        .executableTarget(
            name: "MoleMonitor",
            dependencies: ["MoleKit"],
            path: "Sources/MoleMonitor"
        ),
        .testTarget(
            name: "MoleGUITests",
            dependencies: ["MoleKit"],
            path: "Tests/MoleGUITests",
            resources: [.copy("Fixtures")],
            swiftSettings: testSettings
        ),
    ],
    // Swift 6: data races are compile errors, not runtime surprises.
    swiftLanguageModes: [.v6]
)

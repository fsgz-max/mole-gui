import Testing
import Foundation
@testable import MoleKit

/// The dangerous path: what Mole deletes must be exactly what the preview showed, minus what was unchecked.
@Suite("Cleanup safety")
struct CleanSafetyTests {
    static let home = "/Users/test"

    static func fixture(_ name: String, version: String = "1.76.0") throws -> String {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/mole-\(version)/\(name)", withExtension: nil))
        return try String(contentsOf: url, encoding: .utf8)
            .replacingOccurrences(of: "{HOME}", with: home)
            .replacingOccurrences(of: "{USERCACHE}", with: "/var/folders/xx/C")
    }

    @Test func recordedPreviewAddsUp() throws {
        let scan = CleanParser.parse(stdout: try Self.fixture("clean-dry-run.txt"), ledger: try Self.fixture("clean-list.txt"))
        #expect(CleanSafety.consistencyProblem(scan) == nil)
        #expect(scan.itemCount == 7)
        #expect(scan.categories.map(\.name).contains("User essentials"))
        let paths = scan.categories.flatMap { $0.groups.flatMap(\.items) }.map(\.path)
        #expect(paths.contains(Self.home + "/Library/Caches/com.example.alpha"))
    }

    @Test func misreadPreviewIsCaught() throws {
        // A line the parser did not understand (as after a format change in a new Mole version).
        let ledger = try Self.fixture("clean-list.txt").replacingOccurrences(of: "/Library/Caches/com.example.beta  # 3.0MB",
                                                                             with: "/Library/Caches/com.example.beta  : 3.0MB")
        let scan = CleanParser.parse(stdout: try Self.fixture("clean-dry-run.txt"), ledger: ledger)
        #expect(CleanSafety.consistencyProblem(scan) != nil)
    }

    @Test func verificationFindsLeaksAndUnseenPaths() {
        let h = Self.home
        let shown: Set<String> = [h + "/Library/Caches/a", h + "/Library/Caches/b", h + "/.Trash/x"]
        // Unchecked a; Mole still lists a child of it and a path nobody saw.
        let bad = CleanSafety.verify(recheck: [h + "/Library/Caches/a/sub", h + "/Library/Caches/b", h + "/Library/Caches/new"],
                                     shown: shown, excluded: [h + "/Library/Caches/a"])
        #expect(bad.leaked == [h + "/Library/Caches/a/sub"])
        #expect(bad.unseen == [h + "/Library/Caches/new"])
        #expect(!bad.ok)
        // A folder containing an unchecked path would delete it too.
        #expect(!CleanSafety.verify(recheck: [h + "/Library/Caches"], shown: [h + "/Library/Caches"], excluded: [h + "/Library/Caches/a"]).ok)
        let good = CleanSafety.verify(recheck: [h + "/Library/Caches/b"], shown: shown, excluded: [h + "/Library/Caches/a"])
        #expect(good.ok)
        // The preview's own by-products (a fresh npm debug log, Python bytecode) do not block; anything else new does.
        let byProducts = CleanSafety.verify(recheck: [h + "/.npm/_logs/2026-12-15T18_27_21_791Z-debug-0.log", h + "/Library/Caches/com.apple.python/Applications"],
                                            shown: shown, excluded: [])
        #expect(byProducts.ok)
        #expect(!CleanSafety.verify(recheck: [h + "/.npm/_cacache"], shown: shown, excluded: []).ok)
    }
}

/// Real Mole, a fake home folder, previews only (`--dry-run`): nothing is ever deleted here.
/// Mole also lists caches outside the home folder, so a real cleanup must never run in a test.
/// Runs when MOLEGUI_INTEGRATION=1 (CI installs Mole and sets it).
@Suite("Mole integration (preview only)")
struct MoleIntegrationTests {
    static var enabled: Bool { ProcessInfo.processInfo.environment["MOLEGUI_INTEGRATION"] == "1" && Mole.path != nil }

    static func dryRun(home: String) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: Mole.path ?? "/opt/homebrew/bin/mo")
        p.arguments = ["clean", "--dry-run"]
        var env = ProcessInfo.processInfo.environment
        env["HOME"] = home
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        p.environment = env
        p.currentDirectoryURL = URL(fileURLWithPath: home)
        p.standardInput = FileHandle.nullDevice
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        try? p.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    static func makeHome() throws -> String {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("molegui-home-\(UUID().uuidString)").path
        let files = ["Library/Caches/com.example.alpha/data.bin": 2_000_000, "Library/Caches/com.example.beta/data.bin": 3_000_000,
                     "Library/Logs/com.example.alpha/app.log": 400_000]
        for (rel, size) in files {
            let url = URL(fileURLWithPath: home + "/" + rel)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data((0..<size).map { UInt8(truncatingIfNeeded: $0 &* 31) }).write(to: url)
        }
        return (home as NSString).resolvingSymlinksInPath
    }

    @Test(.enabled(if: enabled)) func uncheckedPathLeavesTheListAndNothingNewAppears() throws {
        let home = try Self.makeHome()
        defer { try? FileManager.default.removeItem(atPath: home) }
        let ledgerPath = home + "/.config/mole/clean-list.txt"
        let firstOut = Self.dryRun(home: home)
        let firstLedger = (try? String(contentsOfFile: ledgerPath, encoding: .utf8)) ?? "(no ledger)"
        let first = CleanParser.parse(stdout: firstOut, ledger: firstLedger)
        #expect(CleanSafety.consistencyProblem(first) == nil)
        let shown = Set(first.categories.flatMap { $0.groups.flatMap(\.items) }.map(\.path))
        let alpha = home + "/Library/Caches/com.example.alpha"
        #expect(shown.contains(alpha), "home \(home)\nledger:\n\(firstLedger.split(separator: "\n").filter { !$0.hasPrefix("#") }.joined(separator: "\n"))\nout:\n\(Ansi.strip(firstOut).suffix(600))")

        // What the app does before deleting: unchecked path into Mole's whitelist, preview again, compare.
        let wl = home + "/.config/mole/whitelist"
        try "# mole_whitelist_format=2\n\(alpha)\n".write(toFile: wl, atomically: true, encoding: .utf8)
        _ = Self.dryRun(home: home)
        let recheck = CleanParser.parseLedger(try String(contentsOfFile: ledgerPath, encoding: .utf8))
            .flatMap(\.1).filter { $0.countedUnder == nil }.map(\.path)
        #expect(!recheck.contains(alpha))
        let check = CleanSafety.verify(recheck: recheck, shown: shown, excluded: [alpha])
        #expect(check.ok, "leaked: \(check.leaked), unseen: \(check.unseen)")
        // Files are untouched: it was a preview.
        #expect(FileManager.default.fileExists(atPath: alpha + "/data.bin"))
    }
}

@Suite("Graphite screens")
struct GraphiteDataTests {
    @Test func lastPreviewBySectionBiggestFirst() throws {
        var ledger = try CleanSafetyTests.fixture("clean-list.txt")
        // A path Mole already counted under its parent must not be added twice.
        ledger = ledger.replacingOccurrences(of: "/Users/test/.Trash/old.bin  # 504KB",
                                             with: "/Users/test/.Trash/old.bin  # 504KB\n/Users/test/.Trash/old.bin/x  # 300KB, counted under /Users/test/.Trash/old.bin")
        #expect(ledger.contains("counted under"))
        let parts = CleanParser.ledgerParts(ledger)
        #expect(parts.map(\.name) == ["Developer tools", "User essentials", "Browsers"])
        #expect(parts[0].bytes == 222_004_000)
        #expect(parts[1].bytes == 5_905_000)
        #expect(parts[2].bytes == 1_500_000)
    }

    @Test func processesAddUpByApp() {
        let ps = """
          402  18.4  51312 /System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer
        34901  16.4 535184 /Applications/Claude.app/Contents/Frameworks/Claude Helper (Renderer).app/Contents/MacOS/Claude Helper (Renderer)
        34879   5.1 107648 /Applications/Claude.app/Contents/Frameworks/Claude Helper.app/Contents/MacOS/Claude Helper
          527   2.0  33264 /System/Library/DriverExtensions/com.apple.DriverKit-AppleBCMWLAN.dext/com.apple.DriverKit-AppleBCMWLAN
        34871   1.5 267648 /Applications/Claude.app/Contents/MacOS/Claude
        """
        let rows = ProcessList.parse(ps, sortByMemory: false, limit: 8, byApp: true)
        #expect(rows.map(\.name) == ["Claude", "WindowServer", "AppleBCMWLAN"])
        #expect(rows[0].count == 3)
        #expect(abs(rows[0].cpu - 23.0) < 0.001)
        #expect(rows[0].bundle == "/Applications/Claude.app")
        #expect(rows[1].bundle == nil)
        let byMemory = ProcessList.parse(ps, sortByMemory: true, limit: 1, byApp: true)
        #expect(byMemory.first?.memory == UInt64(535184 + 107648 + 267648) * 1024)
    }
}

@Suite("Setup on a fresh Mac")
struct SetupTests {
    @Test func onlyHomebrewsOwnPackageIsTaken() {
        let official = #"{"tag_name":"7.0.21","assets":[{"name":"Homebrew-7.0.21.tar.gz","browser_download_url":"https://github.com/Homebrew/brew/releases/download/7.0.21/x.tar.gz"},{"name":"Homebrew.pkg","browser_download_url":"https://github.com/Homebrew/brew/releases/download/7.0.21/Homebrew.pkg"}]}"#
        let asset = Setup.pkgAsset(fromRelease: Data(official.utf8))
        #expect(asset?.name == "Homebrew.pkg")
        #expect(asset?.url.absoluteString == "https://github.com/Homebrew/brew/releases/download/7.0.21/Homebrew.pkg")
        let foreign = #"{"assets":[{"name":"Homebrew.pkg","browser_download_url":"https://example.com/Homebrew.pkg"}]}"#
        #expect(Setup.pkgAsset(fromRelease: Data(foreign.utf8)) == nil)
        #expect(Setup.pkgAsset(fromRelease: Data("not json".utf8)) == nil)
    }

    @Test func signatureNeedsAnAppleIssuedInstallerCertificate() {
        let good = """
        Package "Homebrew.pkg":
           Status: signed by a developer certificate issued by Apple for distribution
           Notarization: trusted by the Apple notary service
           Certificate Chain:
            1. Developer ID Installer: Example (ABCDE12345)
        """
        #expect(Setup.signatureLooksValid(good))
        #expect(!Setup.signatureLooksValid("Status: no signature"))
        #expect(!Setup.signatureLooksValid("Status: signed by a certificate trusted by Mac OS X\n 1. Example"))
    }

    @Test func toolsMessageIsRecognised() {
        #expect(Setup.needsTools("Error: Xcode alone is not sufficient on Sonoma.\nInstall the Command Line Tools:\n  xcode-select --install"))
        #expect(!Setup.needsTools("==> Pouring mole--1.76.0.bottle.tar.gz"))
    }

    @Test func homebrewRunsThroughTheSameRunner() async {
        guard let brew = Setup.brewPath() else { return }   // no Homebrew on this machine
        let out = await MoleJob(args: ["--version"], executable: brew, extraEnvironment: ["HOMEBREW_NO_ENV_HINTS": "1"]).run()
        #expect(out.ok)
        #expect(out.stdout.hasPrefix("Homebrew "))
    }
}

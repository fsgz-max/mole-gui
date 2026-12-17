import Foundation

/// Guards around the one dangerous action in the app: Mole deleting files.
/// 1. The preview must add up: the paths read from Mole's list match Mole's own total (count and size).
///    If a new Mole version changed its format and the app misread it, nothing is deleted.
/// 2. Right before deleting, the preview runs again with the unchecked paths in Mole's whitelist.
///    Only when every unchecked path is gone and nothing unseen appeared does the real cleanup start.
enum CleanSafety {
    /// Mole versions whose output the tests cover (Tests/MoleGUITests/Fixtures).
    static let testedMoleVersions: Set<String> = ["1.76.0"]

    /// nil when the parsed preview agrees with Mole's summary; otherwise why it does not.
    static func consistencyProblem(_ scan: ScanResult) -> String? {
        let items = scan.categories.flatMap { $0.groups.flatMap(\.items) }
        let counted = items.filter { $0.countedUnder == nil }
        let sum = counted.reduce(Int64(0)) { $0 + $1.size }
        guard let total = scan.potentialText.flatMap(Fmt.parseMoleSize) else {
            return items.isEmpty ? nil : "Mole не написал итог предпросмотра"
        }
        if let n = scan.itemCount, n != counted.count {
            return "Mole насчитал \(Fmt.items(n)), а приложение прочитало \(Fmt.items(counted.count))"
        }
        // Mole rounds every size it prints: allow 2 % or 5 MB.
        let slack = max(Int64(Double(total) * 0.02), 5_000_000)
        if abs(sum - total) > slack {
            return "сумма путей \(Fmt.bytes(sum)) не сходится с итогом Mole \(Fmt.bytes(total))"
        }
        return nil
    }

    struct Check: Equatable {
        /// Unchecked paths Mole would still remove (the path itself, inside it, or a folder containing it).
        var leaked: [String]
        /// Paths Mole would remove now that the preview did not show.
        var unseen: [String]
        var ok: Bool { leaked.isEmpty && unseen.isEmpty }
    }

    /// Files the preview itself creates: Mole asks npm for its cache folder (npm writes a new debug log every time)
    /// and runs Python (bytecode cache). They are new on every check, so they cannot block the cleanup.
    static func isScanByProduct(_ path: String) -> Bool {
        if path.contains("/.npm/_logs/") && (path as NSString).lastPathComponent.contains("-debug-") { return true }
        return path.contains("/Library/Caches/com.apple.python/")
    }

    static func verify(recheck: [String], shown: Set<String>, excluded: Set<String>) -> Check {
        let leaked = recheck.filter { p in excluded.contains { Protection.related(p, $0) } }
        let unseen = recheck.filter { !shown.contains($0) && !leaked.contains($0) && !isScanByProduct($0) }
        return Check(leaked: leaked.sorted(), unseen: unseen.sorted())
    }

    /// Paths of a fresh `mo clean --dry-run` (read from the ledger Mole writes).
    static func previewPaths() async -> [String]? {
        let out = await MoleJob(args: ["clean", "--dry-run"]).run()
        guard out.ok || out.stdout.contains("Dry run complete") else { return nil }
        let ledger = (try? String(contentsOfFile: NSHomeDirectory() + "/.config/mole/clean-list.txt", encoding: .utf8)) ?? ""
        return CleanParser.parseLedger(ledger).flatMap(\.1).filter { $0.countedUnder == nil }.map(\.path)
    }
}

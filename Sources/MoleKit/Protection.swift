import Foundation

/// Folders this app never lets Mole clean, and the Mole whitelist that enforces it.
///
/// Mole reads `~/.config/mole/whitelist`. A saved file replaces Mole's optional
/// defaults, so when the file does not exist yet it is created with those
/// defaults plus our protected folders. Unchecked items in the cleanup preview
/// are added for one run only and the original file is restored afterwards.
enum Protection {
    static let home = NSHomeDirectory()

    struct Folder: Hashable { let path: String; let title: String; var builtIn = true }

    /// Never cleaned by default: MCP index, Claude data, and Android/Gradle folders used for
    /// Android development (emulators, SDK and NDK from Homebrew, Gradle caches).
    static let builtIn: [Folder] = [
        .init(path: home + "/.cache/codebase-memory-mcp", title: "индекс MCP"),
        .init(path: home + "/Library/Application Support/Claude", title: "данные Claude"),
        .init(path: home + "/.android", title: "эмулятор Android"),
        .init(path: "/opt/homebrew/share/android-commandlinetools", title: "Android SDK"),
        .init(path: "/opt/homebrew/share/android-ndk", title: "Android NDK"),
        .init(path: home + "/.gradle", title: "Gradle"),
    ]

    static let customKey = "protection.custom"

    /// Folders the user added on the «Белый список» screen or with «Всегда защищать».
    static var custom: [String] {
        get { UserDefaults.standard.stringArray(forKey: customKey) ?? [] }
        set { UserDefaults.standard.set(Array(NSOrderedSet(array: newValue)) as? [String] ?? newValue, forKey: customKey) }
    }

    static var folders: [Folder] {
        builtIn + custom.map { Folder(path: $0, title: ($0 as NSString).lastPathComponent, builtIn: false) }
    }

    static var protectedPaths: [String] { folders.map(\.path) }

    static func title(for path: String) -> String? {
        folders.first { related(path, $0.path) }?.title
    }

    /// True when deleting `path` would touch a protected folder
    /// (the folder itself, something inside it, or a parent that contains it).
    /// Custom entries may be glob patterns such as ~/Library/Caches/Foo*.
    static func isProtected(_ path: String) -> Bool {
        folders.contains { f in
            if f.path.contains("*") || f.path.contains("?") {
                return fnmatch(f.path, path, 0) == 0 || fnmatch(f.path + "/*", path, 0) == 0
            }
            return related(path, f.path)
        }
    }

    /// Adds paths to the always-protected list and to Mole's whitelist.
    static func protect(_ paths: [String]) {
        let clean = paths.map { $0.hasPrefix("~") ? home + $0.dropFirst() : $0 }
            .map { $0.count > 1 && $0.hasSuffix("/") ? String($0.dropLast()) : $0 }
            .filter { Whitelist.canExclude($0.replacingOccurrences(of: "*", with: "x").replacingOccurrences(of: "?", with: "x")) }
        custom = custom + clean.filter { p in !builtIn.contains { $0.path == p } }
        _ = try? Whitelist.ensureProtected()
    }

    static func unprotect(_ path: String) {
        custom = custom.filter { $0 != path }
        Whitelist.removeLines([path])
    }

    static func related(_ a: String, _ b: String) -> Bool {
        a == b || a.hasPrefix(b + "/") || b.hasPrefix(a + "/")
    }
}

enum Whitelist {
    static var fm: FileManager { .default }
    static var file: URL { URL(fileURLWithPath: Protection.home + "/.config/mole/whitelist") }
    static var supportDir: URL {
        URL(fileURLWithPath: Protection.home + "/Library/Application Support/MoleGUI", isDirectory: true)
    }
    static var backupFile: URL { supportDir.appendingPathComponent("whitelist.backup") }

    static let header = """
    # Mole Whitelist - Protected paths won't be deleted
    # mole_whitelist_format=2
    # Saved selections replace optional defaults; built-in safety protections still apply.
    # Add one pattern per line to keep items safe.
    """

    static let tempMarker = "# MoleGUI: temporary exclusions for one cleanup run (restored afterwards)"
    static let guiMarker = "# MoleGUI: always protected"

    /// Mole 1.76 DEFAULT_WHITELIST_PATTERNS (lib/core/base.sh), written out so
    /// creating the file does not drop them.
    static var moleDefaults: [String] {
        let h = Protection.home
        return [
            "\(h)/Library/Caches/ms-playwright",
            "\(h)/Library/Caches/camoufox*",
            "\(h)/Library/Caches/Cypress*",
            "\(h)/.gradle/caches/*",
            "\(h)/.gradle/daemon/*",
            "\(h)/.ollama/models/*",
            "\(h)/Library/Caches/com.nssurge.surge-mac/*",
            "\(h)/Library/Application Support/com.nssurge.surge-mac/*",
            "\(h)/Library/Caches/org.R-project.R/R/renv/*",
            "\(h)/Library/Caches/JetBrains*",
            "\(h)/Library/Caches/com.jetbrains.toolbox*",
            "\(h)/Library/Caches/tealdeer/tldr-pages",
            "\(h)/Library/Application Support/JetBrains*",
            "\(h)/Library/Caches/com.apple.finder",
            "\(h)/Library/Mobile Documents*",
            "FINDER_METADATA",
            "DS_STORE",
        ]
    }

    static func read() -> String? { try? String(contentsOf: file, encoding: .utf8) }

    static func entries(of text: String) -> [String] {
        text.split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
    }

    /// Puts both protected folders into Mole's whitelist. Returns true if the file changed.
    @discardableResult
    static func ensureProtected() throws -> Bool {
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let text = read() {
            let have = Set(entries(of: text))
            let missing = Protection.protectedPaths.filter { !have.contains($0) }
            guard !missing.isEmpty else { return false }
            var out = text
            if !out.hasSuffix("\n") { out += "\n" }
            out += guiMarker + "\n" + missing.joined(separator: "\n") + "\n"
            try out.write(to: file, atomically: true, encoding: .utf8)
            return true
        }
        let body = header + "\n" + moleDefaults.joined(separator: "\n") + "\n"
            + guiMarker + "\n" + Protection.protectedPaths.joined(separator: "\n") + "\n"
        try body.write(to: file, atomically: true, encoding: .utf8)
        return true
    }

    /// Mole rejects whitelist lines with "..", "//" or control characters and
    /// needs absolute paths; such a path cannot be excluded for one run.
    static func canExclude(_ path: String) -> Bool {
        path.hasPrefix("/") && !path.contains("..") && !path.contains("//")
            && !path.contains("$") && path.unicodeScalars.allSatisfy { !CharacterSet.controlCharacters.contains($0) }
    }

    /// Adds `paths` to the whitelist for one run; the previous file is kept in a backup.
    static func applyTemporary(_ paths: [String]) throws {
        try ensureProtected()
        guard let original = read() else { throw NSError(domain: "MoleGUI", code: 1) }
        try fm.createDirectory(at: supportDir, withIntermediateDirectories: true)
        if !fm.fileExists(atPath: backupFile.path) {
            try original.write(to: backupFile, atomically: true, encoding: .utf8)
        }
        guard !paths.isEmpty else { return }
        var out = original
        if !out.hasSuffix("\n") { out += "\n" }
        out += tempMarker + "\n" + paths.joined(separator: "\n") + "\n"
        try out.write(to: file, atomically: true, encoding: .utf8)
    }

    /// Removes exact lines from the whitelist file (keeps comments and everything else).
    static func removeLines(_ lines: [String]) {
        guard let text = read() else { return }
        let drop = Set(lines)
        let kept = text.components(separatedBy: "\n").filter { !drop.contains($0.trimmingCharacters(in: .whitespaces)) }
        try? kept.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
    }

    /// Adds lines if missing (used by the whitelist editor).
    static func addLines(_ lines: [String]) {
        _ = try? ensureProtected()
        guard var text = read() else { return }
        let have = Set(entries(of: text))
        let add = lines.filter { !have.contains($0) }
        guard !add.isEmpty else { return }
        if !text.hasSuffix("\n") { text += "\n" }
        text += add.joined(separator: "\n") + "\n"
        try? text.write(to: file, atomically: true, encoding: .utf8)
    }

    /// True while a cleanup runs with temporary exclusions: the file must not be edited then.
    static var busy: Bool { fm.fileExists(atPath: backupFile.path) }

    /// Puts the whitelist back as it was before `applyTemporary`.
    static func restore() {
        guard let saved = try? String(contentsOf: backupFile, encoding: .utf8) else { return }
        do {
            try saved.write(to: file, atomically: true, encoding: .utf8)
            try fm.removeItem(at: backupFile)
        } catch {
            NSLog("MoleGUI: whitelist restore failed: \(error)")
        }
    }

    /// After a crash mid-cleanup the backup is still there: restore it at launch.
    static func recoverIfNeeded() {
        if fm.fileExists(atPath: backupFile.path) {
            // A `mo clean` left over from a killed app may still be running with the
            // exclusions; restoring now would expose what the user unchecked.
            if cleanRunning() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { recoverIfNeeded() }
                return
            }
            restore()
        }
        _ = try? ensureProtected()
    }

    static func cleanRunning() -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/pgrep")
        p.arguments = ["-f", "mole/.*/bin/(clean|purge).sh"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }
}

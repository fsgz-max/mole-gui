import AppKit

/// Pearcleaner-style uninstall engine: installed apps, the files that belong to one app,
/// leftovers of apps that are gone, and moving files to the Trash.
struct InstalledApp: Identifiable, Hashable {
    enum Group: String { case user = "Пользователь", system = "Система" }
    let path: String
    let name: String
    let bundleID: String
    let version: String
    let executable: String
    let bundleName: String
    let group: Group
    var id: String { path }
}

struct FoundFile: Identifiable, Hashable {
    let path: String
    let isApp: Bool
    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
}

enum AppLibrary {
    static let home = NSHomeDirectory()

    /// Apps in /Applications ("Система") and ~/Applications ("Пользователь"), two folders deep.
    static func scan() -> [InstalledApp] {
        var out: [InstalledApp] = []
        for (root, group) in [("/Applications", InstalledApp.Group.system), (home + "/Applications", .user)] {
            collect(root, depth: 0, group: group, into: &out)
        }
        var seen = Set<String>()
        return out.filter { seen.insert($0.path).inserted }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func collect(_ dir: String, depth: Int, group: InstalledApp.Group, into out: inout [InstalledApp]) {
        guard depth <= 2, let items = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return }
        for item in items where !item.hasPrefix(".") {
            let path = dir + "/" + item
            if item.hasSuffix(".app") {
                guard let b = Bundle(path: path), let id = b.bundleIdentifier, !id.hasPrefix("com.apple.") else { continue }
                let info = b.infoDictionary ?? [:]
                var name = FileManager.default.displayName(atPath: path)
                if name.hasSuffix(".app") { name.removeLast(4) }
                out.append(InstalledApp(path: path, name: name.trimmingCharacters(in: CharacterSet(charactersIn: "\u{200E}\u{200F}")),
                                        bundleID: id, version: info["CFBundleShortVersionString"] as? String ?? "",
                                        executable: info["CFBundleExecutable"] as? String ?? "",
                                        bundleName: info["CFBundleName"] as? String ?? name, group: group))
            } else {
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
                    collect(path, depth: depth + 1, group: group, into: &out)
                }
            }
        }
    }

    /// App file name → Homebrew cask token, from `brew info --cask --json=v2 --installed`.
    static func homebrewCasks() -> [String: String] {
        let brew = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { FileManager.default.isExecutableFile(atPath: $0) }
        guard let brew else { return [:] }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: brew)
        p.arguments = ["info", "--cask", "--json=v2", "--installed"]
        var env = ProcessInfo.processInfo.environment
        env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        p.environment = env
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [:] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let casks = json["casks"] as? [[String: Any]] else { return [:] }
        var out: [String: String] = [:]
        for c in casks {
            guard let token = c["token"] as? String else { continue }
            for art in c["artifacts"] as? [[String: Any]] ?? [] {
                for entry in art["app"] as? [Any] ?? [] {
                    if let s = entry as? String { out[(s as NSString).lastPathComponent] = token }
                }
            }
        }
        return out
    }

    static func size(of path: String) -> Int64 {
        let url = URL(fileURLWithPath: path)
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isDirectoryKey]
        guard let v = try? url.resourceValues(forKeys: keys) else { return 0 }
        if v.isDirectory != true { return Int64(v.totalFileAllocatedSize ?? 0) }
        var total: Int64 = 0
        if let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: [], errorHandler: { _, _ in true }) {
            for case let f as URL in e {
                total += Int64((try? f.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0)
            }
        }
        return total
    }
}

/// Finds the files an app leaves around the system: by bundle ID, by name, and under its vendor's folders.
struct LeftoverFinder {
    let bundleID: String
    let nameKeys: Set<String>
    let prefixNames: [String]
    let vendor: String?

    static let home = NSHomeDirectory()
    static let genericNames: Set<String> = ["update", "updater", "helper", "app", "data", "cache", "caches", "logs",
                                            "google", "microsoft", "apple", "adobe", "default", "settings", "temp"]

    init(app: InstalledApp) {
        bundleID = app.bundleID.lowercased()
        var keys = Set<String>()
        for n in [app.name, app.bundleName, app.executable] where n.count >= 3 {
            keys.insert(n.lowercased())
            keys.insert(n.lowercased().replacingOccurrences(of: " ", with: ""))
        }
        nameKeys = keys.subtracting(Self.genericNames)
        prefixNames = [app.name, app.executable].filter { $0.count >= 3 }
        let parts = app.bundleID.split(separator: ".")
        vendor = parts.count >= 3 ? String(parts[1]).lowercased() : nil
    }

    static var userDirs: [String] {
        ["Application Support", "Caches", "Preferences", "Preferences/ByHost", "Containers", "Group Containers",
         "Saved Application State", "Logs", "HTTPStorages", "WebKit", "Cookies", "LaunchAgents", "Application Scripts",
         "Internet Plug-Ins", "PreferencePanes", "Services", "QuickLook", "Spotlight", "Autosave Information", "Screen Savers"]
            .map { home + "/Library/" + $0 }
    }

    static var systemDirs: [String] {
        ["/Library/Application Support", "/Library/Caches", "/Library/Preferences", "/Library/LaunchAgents",
         "/Library/LaunchDaemons", "/Library/PrivilegedHelperTools", "/Library/Logs", "/Library/Internet Plug-Ins",
         "/Library/PreferencePanes", "/Library/Screen Savers"]
    }

    static var tempDirs: [String] {
        [_CS_DARWIN_USER_CACHE_DIR, _CS_DARWIN_USER_TEMP_DIR].compactMap { key in
            var buf = [CChar](repeating: 0, count: 1024)
            guard confstr(key, &buf, buf.count) > 0 else { return nil }
            let s = String(cString: buf)
            return s.count > 1 && s.hasSuffix("/") ? String(s.dropLast()) : (s.isEmpty ? nil : s)
        }
    }

    /// True when `name` contains the bundle ID as a whole part: "group.com.x.app", "com.x.app.plist", "TEAM.com.x.app".
    func matchesID(_ name: String) -> Bool {
        guard !bundleID.isEmpty else { return false }
        let n = name.lowercased()
        var from = n.startIndex
        while let r = n.range(of: bundleID, range: from..<n.endIndex) {
            let before = r.lowerBound == n.startIndex ? nil : n[n.index(before: r.lowerBound)]
            let after = r.upperBound == n.endIndex ? nil : n[r.upperBound]
            if (before == nil || ".-_ ".contains(before!)) && (after == nil || ".-_ ".contains(after!)) { return true }
            from = r.upperBound
        }
        return false
    }

    func matchesName(_ name: String) -> Bool {
        let lower = name.lowercased()
        let base = (lower as NSString).deletingPathExtension
        return nameKeys.contains(base) || nameKeys.contains(lower)
    }

    func find(appPath: String) -> [FoundFile] {
        var out: [String] = [appPath]
        let fm = FileManager.default
        func list(_ dir: String) -> [String] { (try? fm.contentsOfDirectory(atPath: dir)) ?? [] }

        for dir in Self.userDirs + Self.systemDirs {
            for item in list(dir) where matchesID(item) || matchesName(item) {
                out.append(dir + "/" + item)
            }
        }
        // Crash reports are named "<App>_<id>.plist" / "<App>-<date>.ips".
        for dir in [Self.home + "/Library/Application Support/CrashReporter", Self.home + "/Library/Logs/DiagnosticReports"] {
            for item in list(dir) where prefixNames.contains(where: { item.hasPrefix($0 + "_") || item.hasPrefix($0 + "-") }) {
                out.append(dir + "/" + item)
            }
        }
        // Vendor folders: ~/Library/Application Support/Google/Android File Transfer, ~/Library/Google/…/com.google.x
        if let vendor {
            let roots = [Self.home + "/Library", Self.home + "/Library/Application Support", Self.home + "/Library/Caches",
                         Self.home + "/Library/Logs", "/Library/Application Support"]
            for root in roots {
                for v in list(root) where v.lowercased() == vendor {
                    searchVendor(root + "/" + v, depth: 0, into: &out)
                }
            }
        }
        for dir in Self.tempDirs {
            for item in list(dir) where matchesID(item) { out.append(dir + "/" + item) }
        }
        var seen = Set<String>()
        return out
            .filter { !Protection.isProtected($0) && seen.insert($0).inserted }
            .filter { p in p == appPath || !out.contains { other in other != p && other != appPath && p.hasPrefix(other + "/") } }
            .map { FoundFile(path: $0, isApp: $0 == appPath) }
    }

    private func searchVendor(_ dir: String, depth: Int, into out: inout [String]) {
        guard depth < 4, let items = try? FileManager.default.contentsOfDirectory(atPath: dir) else { return }
        for item in items {
            let path = dir + "/" + item
            if matchesID(item) || matchesName(item) {
                out.append(path)
            } else {
                var isDir: ObjCBool = false
                if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue, !item.hasSuffix(".app") {
                    searchVendor(path, depth: depth + 1, into: &out)
                }
            }
        }
    }
}

/// Files of apps that are no longer installed (named by bundle ID in the user's Library).
struct OrphanGroup: Identifiable, Hashable {
    let bundleID: String
    var files: [String]
    var id: String { bundleID }
}

enum OrphanFinder {
    static func scan(installed: [InstalledApp]) -> [OrphanGroup] {
        let installedIDs = Set(installed.map { $0.bundleID.lowercased() })
        // Same vendor as an installed app (com.ea.* with EA app installed): probably still in use, not a leftover.
        let vendors = Set(installed.compactMap { app -> String? in
            let p = app.bundleID.lowercased().split(separator: ".")
            return p.count >= 2 ? p[0] + "." + p[1] : nil
        })
        let re = try? NSRegularExpression(pattern: "^[a-z0-9][a-z0-9-]*(\\.[a-z0-9][a-z0-9-]*){2,}$", options: [.caseInsensitive])
        var groups: [String: [String]] = [:]
        let dirs = ["Application Support", "Caches", "Preferences", "Containers", "Group Containers", "Saved Application State",
                    "HTTPStorages", "WebKit", "Logs", "LaunchAgents", "Application Scripts", "Cookies"]
            .map { AppLibrary.home + "/Library/" + $0 }
        for dir in dirs {
            for item in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] {
                var token = item
                for ext in [".plist", ".savedState", ".binarycookies"] where token.hasSuffix(ext) { token.removeLast(ext.count) }
                if token.hasPrefix("group.") { token.removeFirst(6) }
                if let dot = token.firstIndex(of: "."), token[..<dot].count == 10, token[..<dot].uppercased() == token[..<dot] {
                    token = String(token[token.index(after: dot)...])     // team-ID prefix of group containers
                }
                let lower = token.lowercased()
                guard let re, re.firstMatch(in: token, range: NSRange(token.startIndex..., in: token)) != nil,
                      !lower.hasPrefix("com.apple."), !lower.hasPrefix("com.anthropic."), !lower.hasPrefix("local.molegui"),
                      !installedIDs.contains(where: { lower == $0 || lower.hasPrefix($0 + ".") || $0.hasPrefix(lower + ".") }),
                      !vendors.contains(lower.split(separator: ".").prefix(2).joined(separator: ".")),
                      NSWorkspace.shared.urlForApplication(withBundleIdentifier: token) == nil else { continue }
                let path = dir + "/" + item
                guard !Protection.isProtected(path) else { continue }
                groups[lower, default: []].append(path)
            }
        }
        return groups.map { OrphanGroup(bundleID: $0.key, files: $0.value.sorted()) }.sorted { $0.bundleID < $1.bundleID }
    }
}

enum Trash {
    struct Result { var moved: [String] = []; var failed: [String: String] = [:] }

    /// Moves files to the user's Trash. Files the user cannot move go through macOS's own
    /// administrator dialog (the password is typed into macOS, never into this app).
    static func move(_ paths: [String], reason: String) -> Result {
        var result = Result()
        var needAdmin: [String] = []
        for p in paths {
            do {
                try FileManager.default.trashItem(at: URL(fileURLWithPath: p), resultingItemURL: nil)
                result.moved.append(p)
            } catch {
                let ns = error as NSError
                if ns.code == NSFileWriteNoPermissionError || ns.code == NSFileWriteVolumeReadOnlyError || ns.code == 513 {
                    needAdmin.append(p)
                } else if !FileManager.default.fileExists(atPath: p) {
                    result.moved.append(p)
                } else {
                    result.failed[p] = ns.localizedDescription
                }
            }
        }
        guard !needAdmin.isEmpty else { return result }
        let trash = NSHomeDirectory() + "/.Trash/"
        let stamp = Int(Date().timeIntervalSince1970)
        func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
        let cmd = needAdmin.map { p in "/bin/mv -f \(q(p)) \(q(trash + (p as NSString).lastPathComponent + " \(stamp)"))" }
            .joined(separator: " && ")
        let escaped = cmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let prompt = reason.replacingOccurrences(of: "\"", with: "'")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", "do shell script \"\(escaped)\" with prompt \"\(prompt)\" with administrator privileges"]
        let err = Pipe()
        p.standardError = err
        p.standardOutput = FileHandle.nullDevice
        if (try? p.run()) != nil { p.waitUntilExit() }
        let text = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        for path in needAdmin {
            if FileManager.default.fileExists(atPath: path) {
                result.failed[path] = text.contains("-128") ? "пароль администратора не введён" : "нужны права администратора"
            } else {
                result.moved.append(path)
            }
        }
        return result
    }
}

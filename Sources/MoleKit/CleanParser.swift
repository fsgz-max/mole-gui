import Foundation

struct MoleRow: Identifiable, Hashable {
    enum Kind { case dry, ok, warn, hint }
    let id = UUID()
    let kind: Kind
    let label: String
    let detail: String
    var sub: [String] = []
}

struct CleanItem: Identifiable, Hashable {
    var id: String { path }
    let path: String
    let size: Int64
    /// Mole already counted these bytes under a parent path ("counted under …").
    let countedUnder: String?
}

struct CleanGroup: Identifiable {
    let id: String
    let name: String
    var items: [CleanItem]
    /// Cleaned by a tool command or as a whole (npm, Homebrew, Trash…): all or nothing.
    var toolRoot: String?
    var toolNote: String?
    var bundlePath: String?
}

struct CleanCategory: Identifiable {
    var id: String { name }
    let name: String
    var rows: [MoleRow] = []
    var groups: [CleanGroup] = []
    var info: RU.SectionInfo { RU.section(name) }
    var isHintOnly: Bool { name == "Large files" }
    var hasWork: Bool { !groups.isEmpty || rows.contains { $0.kind == .dry } }
}

struct ScanResult {
    var categories: [CleanCategory] = []
    var hints: [MoleRow] = []
    var warnings: [String] = []
    var deferred: [String] = []
    var potentialText: String?
    var itemCount: Int?
    var systemIncluded = false
    var date = Date()
    var rawOutput = ""
}

enum CleanParser {
    static let home = NSHomeDirectory()

    /// Folders Mole cleans with the tool's own command or as one unit.
    static var toolRoots: [(root: String, name: String, note: String)] {
        [
            (home + "/.npm", "npm", "Чистится командой npm cache clean целиком."),
            (home + "/Library/Caches/Homebrew", "Homebrew", "Чистится командой brew cleanup целиком."),
            (home + "/Library/Caches/pip", "pip", "Чистится командой pip cache purge целиком."),
            (home + "/.cache/uv", "uv", "Чистится командой uv cache prune: удаляются только неиспользуемые файлы."),
            (home + "/.cache/gh", "GitHub CLI", "Чистится командой gh целиком."),
            (home + "/Library/pnpm/store", "pnpm", "Чистится командой pnpm store prune."),
            (home + "/.bun/install/cache", "bun", "Чистится командой bun целиком."),
            (home + "/.cache/node/corepack", "Corepack", "Чистится командой corepack целиком."),
            (home + "/.Trash", "Корзина", "Корзина очищается целиком и безвозвратно."),
        ]
    }

    static let rowToolPath: [String: String] = [
        "npm cache": "/.npm", "Homebrew cleanup": "/Library/Caches/Homebrew",
        "Homebrew cache": "/Library/Caches/Homebrew", "pip cache": "/Library/Caches/pip",
        "uv cache": "/.cache/uv", "GitHub CLI cache": "/.cache/gh", "pnpm cache": "/Library/pnpm/store",
        "bun cache": "/.bun/install/cache", "Corepack cache": "/.cache/node/corepack", "Trash": "/.Trash",
    ]

    static func parse(stdout: String, ledger: String) -> ScanResult {
        var result = ScanResult()
        result.rawOutput = stdout
        var order: [String] = []
        var rowsBySection: [String: [MoleRow]] = [:]
        var current: String?

        for rawLine in stdout.components(separatedBy: "\n") {
            let line = Ansi.strip(rawLine)
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { continue }
            if t.hasPrefix("➤ ") {
                let name = String(t.dropFirst(2))
                current = name
                if rowsBySection[name] == nil { order.append(name); rowsBySection[name] = [] }
                continue
            }
            if t.hasPrefix("=====") { current = nil; continue }
            if t.hasPrefix("Potential space:") {
                let rest = t.replacingOccurrences(of: "Potential space:", with: "")
                let parts = rest.components(separatedBy: "·").map { $0.trimmingCharacters(in: .whitespaces) }
                result.potentialText = parts.first
                if parts.count > 1, let n = Int(parts[1].split(separator: " ").first ?? "") { result.itemCount = n }
                continue
            }
            if t.hasPrefix("Skipped in this preview") {
                result.deferred = (t.components(separatedBy: "·").last ?? "")
                    .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                continue
            }
            if t.contains("system preview included") { result.systemIncluded = true; continue }
            guard let section = current else { continue }

            if let first = t.unicodeScalars.first, "○✓◎⊙●☻".unicodeScalars.contains(first), line.hasPrefix("  ") && !line.hasPrefix("    ") {
                let kind: MoleRow.Kind
                switch first {
                case "○": kind = .dry
                case "✓": kind = .ok
                case "⊙": kind = .hint
                default: kind = .warn
                }
                let body = String(t.dropFirst()).trimmingCharacters(in: .whitespaces)
                let (label, detail) = splitRow(body)
                let row = MoleRow(kind: kind, label: label, detail: detail)
                if kind == .hint { result.hints.append(row) }
                else if kind == .warn { result.warnings.append(body) }
                rowsBySection[section, default: []].append(row)
            } else if line.hasPrefix("    "), var rows = rowsBySection[section], !rows.isEmpty {
                rows[rows.count - 1].sub.append(t)
                rowsBySection[section] = rows
            }
        }

        let ledgerSections = parseLedger(ledger)
        for (name, _) in ledgerSections where rowsBySection[name] == nil {
            order.append(name); rowsBySection[name] = []
        }

        for name in order {
            var cat = CleanCategory(name: name, rows: rowsBySection[name] ?? [])
            let items = ledgerSections.first { $0.0 == name }?.1 ?? []
            cat.groups = groupItems(items)
            // Tool cleanups Mole lists without a file list ("uv cache · would clean").
            for row in cat.rows where row.kind == .dry {
                guard let rel = rowToolPath[row.label] else { continue }
                let root = home + rel
                if cat.groups.contains(where: { $0.toolRoot == root }) { continue }
                let tool = toolRoots.first { $0.root == root }
                cat.groups.append(CleanGroup(id: "tool:" + root, name: tool?.name ?? row.label, items: [],
                                             toolRoot: root, toolNote: tool?.note))
            }
            result.categories.append(cat)
        }
        return result
    }

    static func splitRow(_ body: String) -> (String, String) {
        if let r = body.range(of: " · ") {
            return (String(body[..<r.lowerBound]), String(body[r.upperBound...]))
        }
        if let r = body.range(of: ", ") {
            return (String(body[..<r.lowerBound]), String(body[r.upperBound...]))
        }
        return (body, "")
    }

    static func parseLedger(_ text: String) -> [(String, [CleanItem])] {
        var out: [(String, [CleanItem])] = []
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("=== ") && line.hasSuffix(" ===") {
                out.append((String(line.dropFirst(4).dropLast(4)), []))
                continue
            }
            if line.isEmpty || line.hasPrefix("#") || out.isEmpty { continue }
            guard let r = line.range(of: "  # ", options: .backwards) else { continue }
            let path = String(line[..<r.lowerBound])
            let meta = String(line[r.upperBound...])
            let parts = meta.components(separatedBy: ", counted under ")
            let size = Fmt.parseMoleSize(parts[0]) ?? 0
            out[out.count - 1].1.append(CleanItem(path: path, size: size,
                                                  countedUnder: parts.count > 1 ? parts[1] : nil))
        }
        return out
    }

    /// What the last saved preview found, by Mole section, biggest first. Paths Mole
    /// "counted under" a parent are not added twice; large-file hints are not junk.
    static func lastLedgerParts() -> [(name: String, bytes: Int64)] {
        let url = URL(fileURLWithPath: home + "/.config/mole/clean-list.txt")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return ledgerParts(text)
    }

    static func ledgerParts(_ text: String) -> [(name: String, bytes: Int64)] {
        parseLedger(text)
            .filter { $0.0 != "Large files" }
            .map { (name: $0.0, bytes: $0.1.filter { $0.countedUnder == nil }.reduce(0) { $0 + $1.size }) }
            .filter { $0.bytes > 0 }
            .sorted { $0.bytes > $1.bytes }
    }

    /// Reads the summary of the last preview Mole saved (shown on the Overview before a new scan).
    static func lastLedgerSummary() -> (bytes: Int64, date: Date)? {
        let url = URL(fileURLWithPath: home + "/.config/mole/clean-list.txt")
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        var bytes: Int64?
        var date: Date?
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("# Mole Cleanup Preview - ") {
                let f = DateFormatter()
                f.dateFormat = "yyyy-MM-dd HH:mm:ss"
                date = f.date(from: String(line.dropFirst("# Mole Cleanup Preview - ".count)))
            } else if line.hasPrefix("# Potential cleanup: ") {
                bytes = Fmt.parseMoleSize(String(line.dropFirst("# Potential cleanup: ".count)))
            }
        }
        guard let bytes, let date else { return nil }
        return (bytes, date)
    }

    // MARK: Grouping by owner program

    static func groupItems(_ items: [CleanItem]) -> [CleanGroup] {
        var groups: [String: CleanGroup] = [:]
        var order: [String] = []
        for item in items {
            let (key, name, tool, bundle) = owner(of: item.path)
            if groups[key] == nil {
                order.append(key)
                let note = tool.flatMap { root in toolRoots.first { $0.root == root }?.note }
                groups[key] = CleanGroup(id: key, name: name, items: [], toolRoot: tool, toolNote: note, bundlePath: bundle)
            }
            groups[key]?.items.append(item)
        }
        return order.compactMap { groups[$0] }
            .map { g in var g = g; g.items.sort { $0.size > $1.size }; return g }
            .sorted { size(of: $0) > size(of: $1) }
    }

    static func size(of g: CleanGroup) -> Int64 {
        g.items.reduce(0) { $0 + ($1.countedUnder == nil ? $1.size : 0) }
    }

    static func owner(of path: String) -> (key: String, name: String, toolRoot: String?, bundle: String?) {
        for t in toolRoots where path == t.root || path.hasPrefix(t.root + "/") {
            return ("tool:" + t.root, t.name, t.root, nil)
        }
        if path.hasSuffix("/__pycache__") { return ("pycache", "Байт-код Python", nil, nil) }
        if path.hasPrefix("/var/folders/") || path.hasPrefix("/private/var/folders/") {
            return ("varfolders", "Временные файлы macOS", nil, nil)
        }
        let comps = path.split(separator: "/").map(String.init)
        var ownerComponent: String
        if path.hasPrefix(home + "/") {
            let rel = Array(comps.dropFirst(home.split(separator: "/").count))
            if rel.first == "Library", rel.count >= 3,
               ["Caches", "Logs", "Application Support", "Containers", "Group Containers"].contains(rel[1]) {
                ownerComponent = rel[2]
            } else if rel.first == "Library", rel.count >= 2 {
                ownerComponent = rel[1]
            } else if let first = rel.first, first.hasPrefix("."), first.count > 1 {
                ownerComponent = String(first.dropFirst())
            } else {
                ownerComponent = rel.first ?? path
            }
        } else {
            ownerComponent = comps.count >= 2 ? comps[comps.count - 2] : path
        }
        let name = Owner.pretty(ownerComponent)
        var bundle: String?
        if ownerComponent.contains("."), let url = NSWorkspaceLookup.appURL(ownerComponent) { bundle = url }
        return ("owner:" + name.lowercased(), name, nil, bundle)
    }
}

import AppKit
enum NSWorkspaceLookup {
    static func appURL(_ bundleID: String) -> String? {
        var id = bundleID
        if id.hasPrefix("group.") { id.removeFirst(6) }
        for s in [".shared", ".ShipIt"] where id.hasSuffix(s) { id.removeLast(s.count) }
        return NSWorkspace.shared.urlForApplication(withBundleIdentifier: id)?.path
    }
}

import Foundation
import CryptoKit

/// Large/old files and duplicate finders for the «Анализ места» screen.
struct BigFile: Identifiable, Hashable {
    let path: String
    let size: Int64
    let lastUsed: Date?
    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
    var ageDays: Int? { lastUsed.map { Int(Date().timeIntervalSince($0) / 86400) } }
}

struct DuplicateGroup: Identifiable, Hashable {
    let hash: String
    let size: Int64
    var files: [BigFile]
    var id: String { hash }
    var wasted: Int64 { size * Int64(max(files.count - 1, 0)) }
}

enum FileTools {
    static let home = NSHomeDirectory()

    /// Folders never offered for deletion here: system areas, app data and protected folders.
    static func isSafeToTrash(_ path: String) -> Bool {
        guard path.hasPrefix(home + "/") || path.hasPrefix("/Volumes/") || path.hasPrefix("/Users/Shared/") else { return false }
        if Protection.isProtected(path) { return false }
        let rel = String(path.dropFirst(home.count))
        // App data and tool folders (~/Library, ~/Applications, any ~/.hidden) are never offered here:
        // binaries like ~/.local/bin/codebase-memory-mcp live there. Cleaning them is «Очистка»'s job.
        if rel.hasPrefix("/.") { return false }
        let blocked = ["/Library", "/Applications"]
        if blocked.contains(where: { rel == $0 || rel.hasPrefix($0 + "/") }) { return false }
        if path.hasSuffix(".app") { return false }     // apps go through «Удаление программ»
        return path != home && rel.split(separator: "/").count >= 1
    }

    private static let skipDirs: Set<String> = ["Library", ".Trash", "node_modules", ".git", ".build", "Pods", ".gradle", ".android", ".npm", ".cache"]

    /// Files ≥ minSize in the home folder (without ~/Library and tool caches).
    static func bigFiles(minSize: Int64, progress: @escaping (Int) -> Void) -> [BigFile] {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .contentAccessDateKey, .isRegularFileKey, .isDirectoryKey, .isPackageKey]
        guard let e = FileManager.default.enumerator(at: URL(fileURLWithPath: home), includingPropertiesForKeys: keys,
                                                     options: [.skipsPackageDescendants], errorHandler: { _, _ in true }) else { return [] }
        var out: [BigFile] = []
        var seen = 0
        for case let url as URL in e {
            seen += 1
            if seen % 2000 == 0 { progress(seen) }
            guard let v = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            if v.isDirectory == true {
                if skipDirs.contains(url.lastPathComponent) || Protection.isProtected(url.path) { e.skipDescendants() }
                continue
            }
            guard v.isRegularFile == true, let size = v.totalFileAllocatedSize, Int64(size) >= minSize else { continue }
            out.append(BigFile(path: url.path, size: Int64(size), lastUsed: v.contentAccessDate))
        }
        return out.sorted { $0.size > $1.size }
    }

    /// Same content (SHA-256) in the chosen folders; only files ≥ minSize, grouped by size first.
    /// Returns nil when stopped. Hashes are kept between runs while a file's size and date stay the same.
    static func duplicates(in roots: [String], minSize: Int64, stop: StopFlag,
                           progress: @escaping @Sendable (DupeProgress) -> Void) -> [DuplicateGroup]? {
        var p = DupeProgress()
        var lastReport = Date.distantPast
        func report() {
            let now = Date()
            if now.timeIntervalSince(lastReport) > 0.15 { lastReport = now; progress(p) }
        }
        var bySize: [Int64: [BigFile]] = [:]
        var mtimes: [String: Double] = [:]
        let keys: [URLResourceKey] = [.fileSizeKey, .isRegularFileKey, .contentAccessDateKey, .contentModificationDateKey, .isDirectoryKey]
        for root in roots {
            guard let e = FileManager.default.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: keys,
                                                         options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { _, _ in true }) else { continue }
            for case let url as URL in e {
                if stop.isSet { return nil }
                guard let v = try? url.resourceValues(forKeys: Set(keys)) else { continue }
                if v.isDirectory == true {
                    if skipDirs.contains(url.lastPathComponent) || Protection.isProtected(url.path) { e.skipDescendants() }
                    continue
                }
                guard v.isRegularFile == true, let s = v.fileSize, Int64(s) >= minSize else { continue }
                p.listed += 1
                if p.listed % 200 == 0 { report() }
                bySize[Int64(s), default: []].append(BigFile(path: url.path, size: Int64(s), lastUsed: v.contentAccessDate))
                mtimes[url.path] = v.contentModificationDate?.timeIntervalSince1970 ?? 0
            }
        }
        let candidates = bySize.filter { $0.value.count > 1 }
        p.total = candidates.values.reduce(0) { $0 + $1.count }
        progress(p)
        let cache = HashCache.load()
        defer { cache.save() }
        func hash(_ f: BigFile, head: Bool) -> String? {
            let m = mtimes[f.path] ?? 0
            if let h = cache.get(f.path, size: f.size, mtime: m, head: head) { p.fromCache += 1; return h }
            guard let h = sha256(f.path, limit: head ? 64 * 1024 : .max, stop: stop) else { return nil }
            cache.set(f.path, size: f.size, mtime: m, head: head, hash: h)
            return h
        }
        var groups: [String: DuplicateGroup] = [:]
        for (size, files) in candidates {
            // Cheap pass first: only files whose first 64 KB match are read completely.
            var byHead: [String: [BigFile]] = [:]
            for f in files {
                if stop.isSet { return nil }
                p.checked += 1
                p.name = f.name
                report()
                if let h = hash(f, head: true) { byHead[h, default: []].append(f) }
            }
            for (_, same) in byHead where same.count > 1 {
                for f in same {
                    if stop.isSet { return nil }
                    p.name = f.name
                    report()
                    guard let h = hash(f, head: false) else { continue }
                    groups[h, default: DuplicateGroup(hash: h, size: size, files: [])].files.append(f)
                }
            }
        }
        return groups.values.filter { $0.files.count > 1 }
            .map { g in var g = g; g.files.sort { ($0.lastUsed ?? .distantPast) > ($1.lastUsed ?? .distantPast) }; return g }
            .sorted { $0.wasted > $1.wasted }
    }

    static func sha256(_ path: String, limit: Int = .max, stop: StopFlag? = nil) -> String? {
        guard let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        var hasher = SHA256()
        var read = 0
        while read < limit {
            if stop?.isSet == true { return nil }
            let chunk = h.readData(ofLength: min(1 << 20, limit - read))
            if chunk.isEmpty { break }
            read += chunk.count
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

struct DupeProgress: Sendable {
    var listed = 0, total = 0, checked = 0, fromCache = 0
    var name = ""
}

/// A stop button for work on a background thread.
final class StopFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func set() { lock.lock(); value = true; lock.unlock() }
}

/// SHA-256 of files from earlier duplicate searches, valid while size and modification date match.
/// Stored in Application Support/MoleGUI/hash-cache.json; entries of files that are gone drop out after 60 days.
final class HashCache: @unchecked Sendable {
    struct Entry: Codable { var size: Int64; var mtime: Double; var head: String?; var full: String?; var seen: Double }
    private var entries: [String: Entry] = [:]
    private var dirty = false
    static let url = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/MoleGUI/hash-cache.json")

    static func load() -> HashCache {
        let c = HashCache()
        if let data = try? Data(contentsOf: url), let e = try? JSONDecoder().decode([String: Entry].self, from: data) { c.entries = e }
        return c
    }

    func get(_ path: String, size: Int64, mtime: Double, head: Bool) -> String? {
        guard var e = entries[path], e.size == size, e.mtime == mtime else { return nil }
        e.seen = Date().timeIntervalSince1970
        entries[path] = e
        return head ? e.head : e.full
    }

    func set(_ path: String, size: Int64, mtime: Double, head: Bool, hash: String) {
        var e = entries[path].flatMap { $0.size == size && $0.mtime == mtime ? $0 : nil }
            ?? Entry(size: size, mtime: mtime, head: nil, full: nil, seen: 0)
        if head { e.head = hash } else { e.full = hash }
        e.seen = Date().timeIntervalSince1970
        entries[path] = e
        dirty = true
    }

    func save() {
        let old = Date().timeIntervalSince1970 - 60 * 86400
        entries = entries.filter { $0.value.seen > old }
        guard dirty, let data = try? JSONEncoder().encode(entries) else { return }
        try? FileManager.default.createDirectory(at: Self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: Self.url, options: .atomic)
    }
}

/// Squarified treemap layout (Bruls et al.) for the disk map.
enum Treemap {
    struct Tile: Identifiable { let id: Int; let rect: CGRect }

    static func layout(_ sizes: [Double], in rect: CGRect) -> [Tile] {
        let total = sizes.reduce(0, +)
        guard total > 0, rect.width > 0, rect.height > 0 else { return [] }
        let scale = Double(rect.width * rect.height) / total
        var items = sizes.enumerated().map { ($0.offset, $0.element * scale) }.filter { $0.1 > 0 }
        var tiles: [Tile] = []
        var r = rect
        while !items.isEmpty {
            let short = Double(min(r.width, r.height))
            var row: [(Int, Double)] = []
            var best = Double.infinity
            while let next = items.first {
                let candidate = row + [next]
                let w = worst(candidate.map(\.1), short)
                if w > best && !row.isEmpty { break }
                best = w
                row = candidate
                items.removeFirst()
            }
            let area = row.reduce(0) { $0 + $1.1 }
            let thickness = CGFloat(area / short)
            var offset: CGFloat = 0
            for (i, a) in row {
                let len = CGFloat(a) / thickness
                let t = r.width >= r.height
                    ? CGRect(x: r.minX, y: r.minY + offset, width: thickness, height: len)
                    : CGRect(x: r.minX + offset, y: r.minY, width: len, height: thickness)
                tiles.append(Tile(id: i, rect: t))
                offset += len
            }
            r = r.width >= r.height
                ? CGRect(x: r.minX + thickness, y: r.minY, width: r.width - thickness, height: r.height)
                : CGRect(x: r.minX, y: r.minY + thickness, width: r.width, height: r.height - thickness)
        }
        return tiles
    }

    private static func worst(_ areas: [Double], _ side: Double) -> Double {
        let s = areas.reduce(0, +)
        guard let mx = areas.max(), let mn = areas.min(), s > 0, mn > 0 else { return .infinity }
        return max(side * side * mx / (s * s), (s * s) / (side * side * mn))
    }
}

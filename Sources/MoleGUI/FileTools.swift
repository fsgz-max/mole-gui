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
    static func duplicates(in roots: [String], minSize: Int64, progress: @escaping (String) -> Void) -> [DuplicateGroup] {
        var bySize: [Int64: [BigFile]] = [:]
        let keys: [URLResourceKey] = [.fileSizeKey, .isRegularFileKey, .contentAccessDateKey, .isDirectoryKey]
        for root in roots {
            guard let e = FileManager.default.enumerator(at: URL(fileURLWithPath: root), includingPropertiesForKeys: keys,
                                                         options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { _, _ in true }) else { continue }
            for case let url as URL in e {
                guard let v = try? url.resourceValues(forKeys: Set(keys)) else { continue }
                if v.isDirectory == true {
                    if skipDirs.contains(url.lastPathComponent) { e.skipDescendants() }
                    continue
                }
                guard v.isRegularFile == true, let s = v.fileSize, Int64(s) >= minSize else { continue }
                bySize[Int64(s), default: []].append(BigFile(path: url.path, size: Int64(s), lastUsed: v.contentAccessDate))
            }
        }
        var groups: [String: DuplicateGroup] = [:]
        for (size, files) in bySize where files.count > 1 {
            // Cheap pass first: only files whose first 64 KB match are read completely.
            var byHead: [String: [BigFile]] = [:]
            for f in files { if let h = sha256(f.path, limit: 64 * 1024) { byHead[h, default: []].append(f) } }
            for (_, same) in byHead where same.count > 1 {
                for f in same {
                    progress(f.name)
                    guard let h = sha256(f.path) else { continue }
                    groups[h, default: DuplicateGroup(hash: h, size: size, files: [])].files.append(f)
                }
            }
        }
        return groups.values.filter { $0.files.count > 1 }
            .map { g in var g = g; g.files.sort { ($0.lastUsed ?? .distantPast) > ($1.lastUsed ?? .distantPast) }; return g }
            .sorted { $0.wasted > $1.wasted }
    }

    static func sha256(_ path: String, limit: Int = .max) -> String? {
        guard let h = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? h.close() }
        var hasher = SHA256()
        var read = 0
        while read < limit {
            let chunk = h.readData(ofLength: min(1 << 20, limit - read))
            if chunk.isEmpty { break }
            read += chunk.count
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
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

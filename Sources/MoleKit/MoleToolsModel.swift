import Foundation

/// The other Mole commands on the «Очистка» screen: `mo purge`, `mo installer`, `mo slim`, `mo history`.
/// Every list comes from Mole's own dry run; nothing is removed before the user confirms.
struct ToolRow: Identifiable, Hashable {
    let path: String          // full path, or "" when it could not be found on disk
    let title: String
    let detail: String
    let size: Int64
    var id: String { path.isEmpty ? title + detail : path }
}

struct HistoryEntry: Identifiable, Decodable, Hashable {
    struct Actions: Decodable, Hashable { var removed = 0, trashed = 0, skipped = 0, failed = 0 }
    let command: String
    let run_id: String
    let started_at: String
    let items: Int?
    let size: String?
    let actions: Actions?
    var id: String { run_id }
}

enum MoleTab: String, CaseIterable, Identifiable {
    case caches = "Кэши и журналы", projects = "Проекты", installers = "Установщики", slim = "Intel-код", history = "Журнал"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .caches: return "trash"
        case .projects: return "folder.badge.gearshape"
        case .installers: return "shippingbox"
        case .slim: return "scissors"
        case .history: return "clock.arrow.circlepath"
        }
    }
}

@MainActor
final class MoleToolsModel: ObservableObject {
    @Published var tab: MoleTab = .caches
    @Published var projects: [ToolRow] = []
    @Published var projectsDate: Date?
    @Published var projectsOff: Set<String> = []
    @Published var installers: [ToolRow] = []
    @Published var installersOn: Set<String> = []
    @Published var slim: [ToolRow] = []
    @Published var history: [HistoryEntry] = []
    @Published var loading: MoleTab?
    @Published var message: String?

    // MARK: Project build folders (mo purge)

    func scanProjects() {
        guard loading == nil else { return }
        loading = .projects
        message = nil
        Task {
            let out = await MoleJob(args: ["purge", "--dry-run"]).run()
            self.projects = Self.parsePurge(out.stdout)
            self.projectsOff = self.projectsOff.filter { p in self.projects.contains { $0.path == p } }
            self.projectsDate = Date()
            self.loading = nil
        }
    }

    /// "✓ [DRY RUN] ~/Projects/shop/app/build, 114.7MB"
    nonisolated static func parsePurge(_ stdout: String, roots: [String] = purgeRoots()) -> [ToolRow] {
        let home = NSHomeDirectory()
        return stdout.components(separatedBy: "\n").compactMap { raw in
            let line = Ansi.strip(raw).trimmingCharacters(in: .whitespaces)
            guard let r = line.range(of: "[DRY RUN] "), let comma = line.range(of: ", ", options: .backwards), comma.lowerBound > r.upperBound else { return nil }
            var path = String(line[r.upperBound..<comma.lowerBound])
            if path.hasPrefix("~/") { path = home + path.dropFirst(1) }
            let sizeText = String(line[comma.upperBound...])
            return ToolRow(path: path, title: Fmt.shortPath(path), detail: "проект \(projectName(path, roots: roots))",
                           size: Fmt.parseMoleSize(sizeText) ?? 0)
        }
    }

    /// Folders Mole searches for projects: ~/.config/mole/purge_paths, else its defaults.
    nonisolated static func purgeRoots() -> [String] {
        let h = NSHomeDirectory()
        let text = (try? String(contentsOfFile: h + "/.config/mole/purge_paths", encoding: .utf8)) ?? ""
        let custom = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
            .map { $0.hasPrefix("~/") ? h + $0.dropFirst(1) : $0 }
        let defaults = ["www", "dev", "Projects", "GitHub", "Code", "Workspace", "Repos", "Development", "Developer"].map { h + "/" + $0 }
        return custom.isEmpty ? defaults : custom
    }

    /// ~/Projects/shop/app/build under the root ~/Projects → "shop"; a root that is itself a project keeps its own name.
    nonisolated static func projectName(_ path: String, roots: [String]) -> String {
        let root = roots.filter { path.hasPrefix($0 + "/") }.max { $0.count < $1.count }
        guard let root else { return ((path as NSString).deletingLastPathComponent as NSString).lastPathComponent }
        let parts = path.dropFirst(root.count + 1).split(separator: "/")
        return parts.count >= 2 ? String(parts[0]) : (root as NSString).lastPathComponent
    }

    var projectsFresh: Bool { projectsDate.map { Date().timeIntervalSince($0) < CleanModel.freshness } ?? false }
    var projectsChosen: [ToolRow] { projects.filter { !projectsOff.contains($0.path) && !Protection.isProtected($0.path) } }

    /// Unchecked folders go into Mole's whitelist for this run. Right before deleting, the dry run is repeated
    /// with that whitelist: if Mole would now remove anything that was not on the screen, nothing is deleted.
    func purgeChosen() {
        guard loading == nil, projectsFresh else { return }
        let expected = Set(projectsChosen.map(\.path))
        let off = projects.map(\.path).filter { !expected.contains($0) }
        guard !expected.isEmpty else { return }
        loading = .projects
        Task {
            defer { self.loading = nil }
            do { try Whitelist.applyTemporary(off) } catch {
                self.message = "Не удалось записать белый список Mole: \(error.localizedDescription)"
                return
            }
            let check = Self.parsePurge(await MoleJob(args: ["purge", "--dry-run"]).run().stdout)
            guard Set(check.map(\.path)) == expected else {
                Whitelist.restore()
                self.projects = Self.parsePurge(await MoleJob(args: ["purge", "--dry-run"]).run().stdout)
                self.projectsOff = []
                self.projectsDate = Date()
                self.message = "Список папок изменился с момента предпросмотра. Ничего не удалено — проверьте новый список."
                return
            }
            let before = Disk.free()
            let out = await MoleJob(args: ["purge", "--yes"]).run()
            Whitelist.restore()
            let freed = max(Disk.free() - before, 0)
            self.message = out.ok
                ? "Удалено папок сборки: \(expected.count). Освободилось \(Fmt.bytes(freed))."
                : "Mole завершился с кодом \(out.status). " + Ansi.strip(out.stderr).prefix(300)
            self.projects = []
            self.projectsDate = nil
            self.projectsOff = []
        }
    }

    // MARK: Installers (mo installer)

    func scanInstallers() {
        guard loading == nil else { return }
        loading = .installers
        message = nil
        Task {
            let out = await MoleJob(args: ["installer", "--dry-run"]).run()
            let rows = await Task.detached { Self.parseInstallers(out.stdout) }.value
            self.installers = rows
            self.installersOn = self.installersOn.filter { p in rows.contains { $0.path == p } }
            self.loading = nil
        }
    }

    nonisolated static let installerDirs: [String: [String]] = {
        let h = NSHomeDirectory()
        return ["Downloads": [h + "/Downloads", h + "/Downloads/Telegram Desktop"], "Desktop": [h + "/Desktop"],
                "Documents": [h + "/Documents"], "Public": [h + "/Public"],
                "Homebrew": [h + "/Library/Caches/Homebrew/downloads", h + "/Library/Caches/Homebrew"]]
    }()

    /// "  LuLu_4.6.0.dmg      6.7MB | Homebrew"; the path is looked up where Mole looks (two levels deep).
    nonisolated static func parseInstallers(_ stdout: String) -> [ToolRow] {
        stdout.components(separatedBy: "\n").compactMap { raw in
            let line = Ansi.strip(raw)
            guard let bar = line.range(of: " | ", options: .backwards) else { return nil }
            let left = line[..<bar.lowerBound].trimmingCharacters(in: .whitespaces)
            let source = line[bar.upperBound...].trimmingCharacters(in: .whitespaces)
            guard let gap = left.range(of: #"\s{2,}\S+$"#, options: .regularExpression) else { return nil }
            let name = String(left[..<gap.lowerBound]).trimmingCharacters(in: .whitespaces)
            let size = Fmt.parseMoleSize(left[gap].trimmingCharacters(in: .whitespaces)) ?? 0
            let path = locate(name, dirs: installerDirs[source] ?? installerDirs.values.flatMap { $0 })
            return ToolRow(path: path ?? "", title: name, detail: RU.installerSource(source), size: size)
        }
    }

    nonisolated static func locate(_ name: String, dirs: [String]) -> String? {
        let fm = FileManager.default
        for dir in dirs {
            guard let e = fm.enumerator(atPath: dir) else { continue }
            while let rel = e.nextObject() as? String {
                if e.level >= 2 { e.skipDescendants() }
                let last = (rel as NSString).lastPathComponent
                guard last == name || last.hasSuffix("--" + name) else { continue }
                let full = dir + "/" + rel
                if (try? fm.destinationOfSymbolicLink(atPath: full)) != nil { continue }
                return full
            }
        }
        return nil
    }

    func trashInstallers() {
        let paths = installers.filter { installersOn.contains($0.path) && !$0.path.isEmpty }.map(\.path)
        guard !paths.isEmpty else { return }
        AppDelegate.shared?.watchers.suppressTrash()
        let r = Trash.move(paths, reason: "Mole GUI перемещает установщики в Корзину.")
        message = "В Корзину: \(Fmt.items(r.moved.count))." + (r.failed.isEmpty ? "" : " Не удалось: \(r.failed.count).")
        installersOn = []
        scanInstallers()
    }

    // MARK: Intel code in universal apps (mo slim)

    func scanSlim() {
        guard loading == nil else { return }
        loading = .slim
        message = nil
        Task {
            let out = await MoleJob(args: ["slim", "--dry-run"]).run()
            self.slim = Self.parseSlim(out.stdout)
            self.loading = nil
        }
    }

    /// "  Visual Studio Code   214.1MB"
    nonisolated static func parseSlim(_ stdout: String) -> [ToolRow] {
        stdout.components(separatedBy: "\n").compactMap { raw in
            let line = Ansi.strip(raw)
            guard line.hasPrefix("  "), let gap = line.range(of: #"\s{2,}[\d.]+[KMGT]?B\s*$"#, options: .regularExpression) else { return nil }
            let name = line[..<gap.lowerBound].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { return nil }
            let app = ["/Applications/\(name).app", NSHomeDirectory() + "/Applications/\(name).app"].first { FileManager.default.fileExists(atPath: $0) }
            return ToolRow(path: app ?? "", title: name, detail: "код для Intel",
                           size: Fmt.parseMoleSize(line[gap].trimmingCharacters(in: .whitespaces)) ?? 0)
        }
    }

    // MARK: History (mo history)

    func loadHistory() {
        guard loading == nil else { return }
        loading = .history
        Task {
            let out = await MoleJob(args: ["history", "--json", "--limit", "100"]).run()
            struct Root: Decodable { let sessions: [HistoryEntry] }
            self.history = (try? JSONDecoder().decode(Root.self, from: Data(out.stdout.utf8)))?.sessions ?? []
            self.loading = nil
        }
    }

    nonisolated static func commandName(_ c: String) -> String {
        let dry = c.hasSuffix("-dry-run")
        let base = dry ? String(c.dropLast(8)) : c
        let names = ["clean": "Очистка", "optimize": "Оптимизация", "purge": "Папки сборки", "installer": "Установщики",
                     "uninstall": "Удаление программ", "slim": "Удаление Intel-кода", "analyze": "Анализ места"]
        let n = names[base] ?? base
        return dry ? "\(n): предпросмотр" : n
    }
}

extension RU {
    static func installerSource(_ s: String) -> String {
        ["Downloads": "Загрузки", "Desktop": "Рабочий стол", "Documents": "Документы", "Public": "Общая",
         "Homebrew": "кэш Homebrew", "iCloud": "iCloud", "Mail": "вложения Почты", "Telegram": "Telegram"][s] ?? s
    }
}

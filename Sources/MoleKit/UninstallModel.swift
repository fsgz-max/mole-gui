import SwiftUI

/// Uninstall screen state: Pearcleaner-style app list, files per app with checkboxes, leftovers of removed apps.
@MainActor
final class UninstallModel: ObservableObject {
    enum Tab: String, CaseIterable, Identifiable { case apps = "Программы", orphans = "Остатки", updates = "Обновления"; var id: String { rawValue } }

    @Published var tab: Tab = .apps
    @Published var apps: [InstalledApp] = []
    @Published var loading = false
    @Published var sizes: [String: Int64] = [:]
    @Published var casks: [String: String] = [:]          // "Pearcleaner.app" → "pearcleaner"
    @Published var search = ""
    @Published var selected: InstalledApp? { didSet { if oldValue != selected { scanSelected() } } }
    @Published var files: [FoundFile] = []
    @Published var checked: Set<String> = []
    @Published var scanning = false
    @Published var scannedAt: Date?
    @Published var resetOnly = false { didSet { applyResetMode() } }
    @Published var alsoBrew = true
    @Published var working = false
    @Published var message: String?
    @Published var orphans: [OrphanGroup] = []
    @Published var orphanChecked: Set<String> = []
    @Published var orphansLoading = false

    func isProtectedApp(_ a: InstalledApp) -> Bool {
        a.bundleID == "com.anthropic.claudefordesktop" || a.path.hasSuffix("/Claude.app") || a.bundleID == "local.molegui"
    }

    func caskToken(_ a: InstalledApp) -> String? { casks[(a.path as NSString).lastPathComponent] }

    func filtered(_ group: InstalledApp.Group) -> [InstalledApp] {
        apps.filter { $0.group == group && (search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)) }
    }

    func load() {
        guard !loading else { return }
        loading = true
        Task.detached(priority: .userInitiated) {
            let list = AppLibrary.scan()
            await MainActor.run {
                self.apps = list
                self.loading = false
                if let sel = self.selected, !list.contains(sel) { self.selected = nil }
                self.measure(list.map(\.path))
            }
            let casks = AppLibrary.homebrewCasks()
            await MainActor.run { self.casks = casks }
        }
    }

    private func measure(_ paths: [String]) {
        let todo = paths.filter { sizes[$0] == nil }
        Task.detached(priority: .utility) {
            await withTaskGroup(of: (String, Int64?).self) { group in
                var it = todo.makeIterator()
                for _ in 0..<3 { if let p = it.next() { group.addTask { (p, UninstallModel.du(p)) } } }
                while let (p, size) = await group.next() {
                    if let size { await MainActor.run { self.sizes[p] = size } }
                    if let next = it.next() { group.addTask { (next, UninstallModel.du(next)) } }
                }
            }
        }
    }

    nonisolated static func du(_ path: String) -> Int64? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/du")
        p.arguments = ["-sk", path]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\t").first.flatMap { Int64($0) }.map { $0 * 1024 }
    }

    // MARK: Files of one app

    func scanSelected() {
        files = []
        checked = []
        message = nil
        resetOnly = false
        guard let app = selected else { return }
        scanning = true
        Task.detached(priority: .userInitiated) {
            let found = LeftoverFinder(app: app).find(appPath: app.path)
            await MainActor.run {
                guard self.selected == app else { return }
                self.files = found
                self.checked = Set(found.map(\.path))
                self.scanning = false
                self.scannedAt = Date()
                self.measure(found.map(\.path))
            }
        }
    }

    private func applyResetMode() {
        guard let app = selected else { return }
        if resetOnly { checked.remove(app.path) } else if files.contains(where: { $0.isApp }) { checked.insert(app.path) }
    }

    var checkedBytes: Int64 { checked.reduce(0) { $0 + (sizes[$1] ?? 0) } }

    func toggle(_ f: FoundFile) {
        if checked.contains(f.path) { checked.remove(f.path) } else { checked.insert(f.path) }
        if f.isApp { resetOnly = !checked.contains(f.path) }
    }

    func isRunning(_ a: InstalledApp) -> Bool {
        NSWorkspace.shared.runningApplications.contains { $0.bundleURL?.path == a.path || $0.bundleIdentifier == a.bundleID }
    }

    /// Moves the checked files to the Trash. Quits the app first when it is running and its bundle is removed.
    func removeChecked() {
        guard let app = selected, !isProtectedApp(app), !checked.isEmpty, !working else { return }
        working = true
        message = nil
        let paths = files.map(\.path).filter { checked.contains($0) }
        let removingApp = paths.contains(app.path)
        let token = removingApp && alsoBrew ? caskToken(app) : nil
        for r in NSWorkspace.shared.runningApplications where r.bundleIdentifier == app.bundleID { r.terminate() }
        AppDelegate.shared?.watchers.suppressTrash()
        Task.detached(priority: .userInitiated) {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            let result = Trash.move(paths, reason: "Mole GUI перемещает файлы программы «\(app.name)» в Корзину.")
            let brewNote = (token != nil && result.failed[app.path] == nil) ? UninstallModel.brewForget(token!) : ""
            await MainActor.run {
                self.working = false
                let bytes = result.moved.reduce(Int64(0)) { $0 + (self.sizes[$1] ?? 0) }
                var text = "В Корзину перемещено: \(Fmt.items(result.moved.count)), \(Fmt.bytes(bytes))."
                if !result.failed.isEmpty { text += " Не удалось: \(result.failed.count) — \(result.failed.values.first ?? "")." }
                if !brewNote.isEmpty { text += " " + brewNote }
                self.message = text
                if removingApp && result.failed[app.path] == nil {
                    self.apps.removeAll { $0 == app }
                    self.selected = nil
                    self.message = text
                } else {
                    self.scanSelected()
                    self.message = text
                }
            }
        }
    }

    /// The app is already in the Trash: let Homebrew drop its record too.
    nonisolated static func brewForget(_ token: String) -> String {
        guard let brew = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else { return "" }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: brew)
        p.arguments = ["uninstall", "--cask", "--force", token]
        var env = ProcessInfo.processInfo.environment
        env["HOMEBREW_NO_AUTO_UPDATE"] = "1"
        p.environment = env
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }
        p.waitUntilExit()
        return p.terminationStatus == 0 ? "Запись Homebrew «\(token)» убрана." : "Homebrew не смог убрать запись «\(token)»: выполните brew uninstall --cask \(token)."
    }

    // MARK: Leftovers of removed apps

    func scanOrphans() {
        orphansLoading = true
        let installed = apps
        Task.detached(priority: .userInitiated) {
            let list = OrphanFinder.scan(installed: installed.isEmpty ? AppLibrary.scan() : installed)
            await MainActor.run {
                self.orphans = list
                self.orphanChecked = []
                self.orphansLoading = false
                self.measure(list.flatMap(\.files))
            }
        }
    }

    func orphanBytes(_ g: OrphanGroup) -> Int64 { g.files.reduce(0) { $0 + (sizes[$1] ?? 0) } }

    var orphanCheckedBytes: Int64 {
        orphans.filter { orphanChecked.contains($0.id) }.reduce(0) { $0 + orphanBytes($1) }
    }

    func removeOrphans() {
        let paths = orphans.filter { orphanChecked.contains($0.id) }.flatMap(\.files)
        guard !paths.isEmpty, !working else { return }
        working = true
        Task.detached(priority: .userInitiated) {
            let result = Trash.move(paths, reason: "Mole GUI перемещает остатки удалённых программ в Корзину.")
            await MainActor.run {
                self.working = false
                self.message = "В Корзину перемещено: \(Fmt.items(result.moved.count))." + (result.failed.isEmpty ? "" : " Не удалось: \(result.failed.count).")
                self.scanOrphans()
            }
        }
    }
}

import AppKit
import Security

/// "Оптимизация": free memory, quit apps, stop heavy processes, review autostart items, Mole optimize.
struct RunningApp: Identifiable, Hashable {
    let pid: pid_t
    let name: String
    let bundleID: String?
    let bundlePath: String?
    let memory: UInt64
    let protectedReason: String?
    var id: pid_t { pid }
}

struct LaunchItem: Identifiable, Hashable {
    let path: String
    let label: String
    let program: String?
    let scope: String          // "Пользователь", "Все пользователи", "Система (root)"
    let runAtLoad: Bool
    let programExists: Bool
    let signer: String         // "Apple", "Developer ID: …", "без подписи", "—"
    let userOwned: Bool
    var id: String { path }
}

struct OptimizeTask: Identifiable, Hashable {
    let id = UUID()
    let title: String
    var lines: [String]
    var warning: Bool
}

@MainActor
final class OptimizeModel: ObservableObject {
    @Published var apps: [RunningApp] = []
    @Published var selected: Set<pid_t> = []
    @Published var heavy: [ProcessInfoRow] = []
    @Published var launchItems: [LaunchItem] = []
    @Published var tasks: [OptimizeTask] = []
    @Published var tasksLoading = false
    @Published var memory = MemoryReader.read() ?? MemorySample()
    @Published var purging = false
    @Published var message: String?
    @Published var consumers: [MemoryConsumer] = []
    @Published var consumersLoading = false
    @Published var advice: [MemoryAdvice] = []
    // «Освободить память»
    @Published var freeShown = false
    @Published var freeItems: [FreeItem] = []
    @Published var freeChecked: Set<String> = []
    @Published var freePurge = true
    @Published var freeRemember = true
    @Published var freeStage: FreeStage = .plan
    var freeCancel = false
    var freeBefore = MemorySample()

    static let protectedBundles: [String: String] = [
        "com.anthropic.claudefordesktop": "в нём работает Claude Code",
        "com.apple.finder": "Finder нужен системе",
        "local.molegui": "это само приложение",
    ]
    static let protectedProcesses: Set<String> = [
        "kernel_task", "launchd", "WindowServer", "loginwindow", "Dock", "SystemUIServer", "ControlCenter",
        "Finder", "MoleGUI", "claude", "Claude", "Claude Helper", "Claude Helper (Renderer)", "Claude Helper (GPU)",
        "coreaudiod", "mds", "mds_stores", "hidd", "bluetoothd", "airportd", "cfprefsd", "distnoted",
    ]

    func refreshAll() {
        refreshMemory()
        refreshApps()
        refreshHeavy()
        loadLaunchItems()
        if tasks.isEmpty { loadOptimizePreview() }
    }

    // MARK: Running apps

    func refreshApps() {
        memory = MemoryReader.read() ?? memory
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        let usage = Self.memoryByBundle(running.compactMap { $0.bundleURL?.path })
        apps = running.map { app in
            let path = app.bundleURL?.path
            let reason = app.bundleIdentifier.flatMap { Self.protectedBundles[$0] }
                ?? (app.processIdentifier == ProcessInfo.processInfo.processIdentifier ? "это само приложение" : nil)
            return RunningApp(pid: app.processIdentifier, name: app.localizedName ?? "?", bundleID: app.bundleIdentifier,
                              bundlePath: path, memory: path.flatMap { usage[$0] } ?? 0, protectedReason: reason)
        }
        .sorted { $0.memory > $1.memory }
        selected = selected.filter { pid in apps.contains { $0.pid == pid && $0.protectedReason == nil } }
    }

    /// Memory of an app = all its processes (helpers included), like Activity Monitor's footprint.
    static func memoryByBundle(_ bundles: [String]) -> [String: UInt64] {
        var out: [String: UInt64] = [:]
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return out }
        var pids = [Int32](repeating: 0, count: Int(count) + 32)
        let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        var pathBuf = [CChar](repeating: 0, count: 4096)
        for pid in pids.prefix(Int(max(n, 0))) where pid > 0 {
            guard proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count)) > 0 else { continue }
            let path = String(cBuffer: pathBuf)
            guard let bundle = bundles.first(where: { path.hasPrefix($0 + "/") }) else { continue }
            var info = rusage_info_v2()
            let ok = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
            }
            if ok == 0 { out[bundle, default: 0] += info.ri_phys_footprint }
        }
        return out
    }

    func quit(_ pids: Set<pid_t>, force: Bool) {
        for app in NSWorkspace.shared.runningApplications where pids.contains(app.processIdentifier) {
            guard let target = apps.first(where: { $0.pid == app.processIdentifier }), target.protectedReason == nil else { continue }
            _ = force ? app.forceTerminate() : app.terminate()
        }
        selected.subtract(pids)
        let before = memory.used
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            self.refreshApps()
            let freed = Int64(before) - Int64(self.memory.used)
            self.message = freed > 0 ? "Освобождено около \(Fmt.bytes(freed)) памяти." : "Программы закрыты. Память освобождается постепенно."
        }
    }

    // MARK: Who uses memory

    var uptime: TimeInterval { SystemClock.bootTime.map { Date().timeIntervalSince($0) } ?? 0 }

    func refreshMemory(then done: (@MainActor @Sendable () -> Void)? = nil) {
        memory = MemoryReader.read() ?? memory
        guard !consumersLoading else { return }
        consumersLoading = true
        Task.detached(priority: .userInitiated) {
            let list = MemoryDoctor.consumers()
            await MainActor.run {
                self.consumers = list
                self.memory = MemoryReader.read() ?? self.memory
                self.advice = MemoryDoctor.advice(self.memory, consumers: list, uptime: self.uptime)
                self.consumersLoading = false
                done?()
            }
        }
    }

    /// Quits an app like ⌘Q (it may ask to save), or ends a background process that macOS restarts on demand.
    func close(_ c: MemoryConsumer, force: Bool) {
        guard c.closable else { return }
        let before = memory
        let apps = NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.path == c.bundlePath && c.bundlePath != nil }
        if !apps.isEmpty {
            apps.forEach { _ = force ? $0.forceTerminate() : $0.terminate() }
        } else {
            for pid in c.pids { Darwin.kill(pid, force ? SIGKILL : SIGTERM) }
        }
        message = "Закрываю «\(c.name)»…"
        Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            self.refreshMemory {
                let freed = Int64(before.used) - Int64(self.memory.used)
                let still = self.consumers.contains { $0.id == c.id }
                self.message = (still ? "«\(c.name)» ещё работает: возможно, программа спросила, сохранить ли документы. " : "«\(c.name)» закрыта. ")
                    + (freed > 0 ? "Освободилось около \(Fmt.bytes(freed)): занято \(Int(before.usedPercent.rounded())) % → \(Int(self.memory.usedPercent.rounded())) %."
                                 : "Память освобождается постепенно.")
            }
        }
    }

    // MARK: Heavy processes

    func refreshHeavy() {
        Task.detached(priority: .utility) {
            let rows = ProcessList.top(sortByMemory: true, limit: 12)
            await MainActor.run { self.heavy = rows }
        }
    }

    func canKill(_ p: ProcessInfoRow) -> Bool {
        guard !Self.protectedProcesses.contains(p.name), p.pid > 1,
              p.pid != Int(ProcessInfo.processInfo.processIdentifier) else { return false }
        var info = proc_bsdinfo()
        let size = proc_pidinfo(Int32(p.pid), PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size))
        return size > 0 && info.pbi_uid == getuid()
    }

    func kill(_ p: ProcessInfoRow) {
        guard canKill(p) else { return }
        Darwin.kill(pid_t(p.pid), SIGTERM)
        message = "Процессу «\(p.name)» отправлен сигнал завершения."
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            self.refreshHeavy()
            self.refreshApps()
        }
    }

    // MARK: Free memory (purge)

    /// `purge` needs root: macOS shows its own administrator dialog; the password goes to macOS, not to this app.
    func purge() {
        guard !purging else { return }
        purging = true
        message = nil
        let before = MemoryReader.read()
        Task.detached(priority: .userInitiated) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", "do shell script \"/usr/sbin/purge\" with prompt \"Mole GUI сбрасывает кэш файлов в памяти (команда purge).\" with administrator privileges"]
            let err = Pipe()
            p.standardError = err
            p.standardOutput = FileHandle.nullDevice
            var status: Int32 = -1
            if (try? p.run()) != nil { p.waitUntilExit(); status = p.terminationStatus }
            let errText = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            try? await Task.sleep(nanoseconds: 800_000_000)
            let after = MemoryReader.read()
            let finalStatus = status
            await MainActor.run {
                self.purging = false
                if finalStatus == 0, let b = before, let a = after {
                    self.message = "Кэш файлов сброшен: \(Fmt.bytes(Int64(b.cached))) → \(Fmt.bytes(Int64(a.cached))). Занято \(Int(b.usedPercent.rounded())) % → \(Int(a.usedPercent.rounded())) % — кэш в «занято» не входит, поэтому эта цифра почти не меняется."
                } else if errText.contains("-128") {
                    self.message = "Отменено: пароль администратора не введён."
                } else {
                    self.message = "Не удалось освободить память: \(errText.trimmingCharacters(in: .whitespacesAndNewlines))"
                }
                self.refreshApps()
                self.refreshMemory()
            }
        }
    }

    // MARK: Autostart

    func loadLaunchItems() {
        Task.detached(priority: .utility) {
            let home = NSHomeDirectory()
            let dirs: [(String, String, Bool)] = [
                (home + "/Library/LaunchAgents", "Пользователь", true),
                ("/Library/LaunchAgents", "Все пользователи", false),
                ("/Library/LaunchDaemons", "Система (root)", false),
            ]
            var items: [LaunchItem] = []
            for (dir, scope, user) in dirs {
                for name in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where name.hasSuffix(".plist") {
                    let path = dir + "/" + name
                    let d = NSDictionary(contentsOfFile: path) as? [String: Any] ?? [:]
                    let program = (d["Program"] as? String) ?? (d["ProgramArguments"] as? [String])?.first
                    let exists = program.map { FileManager.default.fileExists(atPath: $0) } ?? false
                    items.append(LaunchItem(path: path, label: d["Label"] as? String ?? name, program: program, scope: scope,
                                            runAtLoad: d["RunAtLoad"] as? Bool ?? false, programExists: exists,
                                            signer: program.map(Self.signer) ?? "—", userOwned: user))
                }
            }
            let found = items.sorted { ($0.scope, $0.label) < ($1.scope, $1.label) }
            await MainActor.run { self.launchItems = found }
        }
    }

    /// Who signed the program: a quick trust hint.
    nonisolated static func signer(_ path: String) -> String {
        var target = URL(fileURLWithPath: path)
        // Point at the .app bundle when the program lives inside one.
        if let r = path.range(of: ".app/") { target = URL(fileURLWithPath: String(path[..<r.lowerBound]) + ".app") }
        var code: SecStaticCode?
        guard FileManager.default.fileExists(atPath: target.path),
              SecStaticCodeCreateWithPath(target as CFURL, [], &code) == errSecSuccess, let code else { return "файл не найден" }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dict = info as? [String: Any] else { return "без подписи" }
        if let team = dict[kSecCodeInfoTeamIdentifier as String] as? String {
            let certs = dict[kSecCodeInfoCertificates as String] as? [SecCertificate] ?? []
            let name = certs.first.flatMap { SecCertificateCopySubjectSummary($0) as String? } ?? team
            return name.replacingOccurrences(of: "Developer ID Application: ", with: "")
        }
        if let id = dict[kSecCodeInfoIdentifier as String] as? String, id.hasPrefix("com.apple.") { return "Apple" }
        return dict[kSecCodeInfoCertificates as String] == nil ? "без подписи" : "подписано"
    }

    func trashLaunchAgent(_ item: LaunchItem) {
        guard item.userOwned else { return }
        let uid = getuid()
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = ["bootout", "gui/\(uid)", item.path]
        p.standardError = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        try? p.run(); p.waitUntilExit()
        do {
            try FileManager.default.trashItem(at: URL(fileURLWithPath: item.path), resultingItemURL: nil)
            message = "«\(item.label)» остановлен и перемещён в Корзину."
        } catch {
            message = "Не удалось убрать «\(item.label)»: \(error.localizedDescription)"
        }
        loadLaunchItems()
    }

    // MARK: Mole optimize

    func loadOptimizePreview() {
        tasksLoading = true
        Task {
            let out = await MoleJob(args: ["optimize", "--dry-run"]).run()
            var list: [OptimizeTask] = []
            for raw in out.stdout.components(separatedBy: "\n") {
                let t = Ansi.strip(raw).trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("➤ ") {
                    list.append(OptimizeTask(title: Self.taskTitle(String(t.dropFirst(2))), lines: [], warning: false))
                } else if let first = t.first, "○✓◎".contains(first), !list.isEmpty {
                    list[list.count - 1].lines.append(String(t.dropFirst()).trimmingCharacters(in: .whitespaces))
                    if first == "◎" { list[list.count - 1].warning = true }
                }
            }
            self.tasks = list
            self.tasksLoading = false
        }
    }

    static func taskTitle(_ s: String) -> String {
        let map = [
            "Finder Cache Refresh": "Обновление кэша Finder", "App State Cleanup": "Сохранённые состояния программ",
            "Broken Config Repair": "Ремонт повреждённых настроек", "Network Cache Refresh": "Сброс DNS-кэша",
            "Database Optimization": "Оптимизация баз данных", "Prevent Finder .DS_Store": "Без .DS_Store на сетевых и USB-дисках",
            "Legacy Overrides": "Старые переопределения", "Network Stack Refresh": "Сетевой стек",
            "Permission Repair": "Права доступа в домашней папке", "Spotlight Optimization": "Индекс Spotlight",
            "Spotlight Orphan Rules": "Лишние правила Spotlight", "Periodic Maintenance": "Периодическое обслуживание",
            "Shared File Lists": "Списки недавних объектов", "Disk Health": "Проверка диска",
            "Login Items": "Объекты входа", "Quarantine Database Cleanup": "База карантина загрузок",
        ]
        return map[s] ?? s
    }
}

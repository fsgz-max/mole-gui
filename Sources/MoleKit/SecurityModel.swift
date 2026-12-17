import AppKit

/// "Безопасность": system protections, signatures of installed apps, risky downloads.
struct SecurityCheck: Identifiable, Hashable {
    enum State { case ok, warn, bad, unknown }
    let id: String
    let title: String
    let state: State
    let detail: String
    let advice: String
}

struct AppSignature: Identifiable, Hashable {
    let path: String
    let name: String
    let signer: String
    let verdict: String      // "нотаризована", "отклонена Gatekeeper", …
    let risky: Bool
    var id: String { path }
}

struct DownloadItem: Identifiable, Hashable {
    let path: String
    let size: Int64
    let date: Date
    let quarantined: Bool
    var id: String { path }
    var name: String { (path as NSString).lastPathComponent }
}

enum Shell {
    /// Runs a system tool and returns its output (stdout + stderr).
    static func run(_ exe: String, _ args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}

@MainActor
final class SecurityModel: ObservableObject {
    @Published var checks: [SecurityCheck] = []
    @Published var apps: [AppSignature] = []
    @Published var downloads: [DownloadItem] = []
    @Published var selectedDownloads: Set<String> = []
    @Published var loading = false
    @Published var appsLoading = false
    @Published var message: String?
    @Published var threats: [ThreatFinding] = []
    @Published var threatsCheckedAt: Date?

    func refresh() {
        guard !loading else { return }
        loading = true
        Task.detached(priority: .userInitiated) {
            let checks = SecurityModel.runChecks()
            let downloads = SecurityModel.scanDownloads()
            let threats = ThreatScan.run()
            await MainActor.run {
                self.threats = threats
                self.threatsCheckedAt = Date()
                self.checks = checks
                self.downloads = downloads
                self.selectedDownloads = self.selectedDownloads.filter { p in downloads.contains { $0.path == p } }
                self.loading = false
            }
        }
        if apps.isEmpty { checkApps() }
    }

    nonisolated static func runChecks() -> [SecurityCheck] {
        var out: [SecurityCheck] = []
        let sip = Shell.run("/usr/bin/csrutil", ["status"]).lowercased()
        out.append(.init(id: "sip", title: "Защита целостности системы (SIP)",
                         state: sip.contains("enabled") ? .ok : (sip.contains("disabled") ? .bad : .unknown),
                         detail: sip.contains("enabled") ? "Включена" : (sip.contains("disabled") ? "Выключена" : "Не удалось узнать"),
                         advice: "Включается только из режима восстановления: выключите Mac, нажмите и держите кнопку питания → «Параметры» → «Утилиты» → «Терминал» → csrutil enable → перезагрузка."))
        let gk = Shell.run("/usr/sbin/spctl", ["--status"]).lowercased()
        out.append(.init(id: "gatekeeper", title: "Gatekeeper (проверка программ)",
                         state: gk.contains("enabled") ? .ok : .bad, detail: gk.contains("enabled") ? "Включён" : "Выключен",
                         advice: "Включить: в Терминале sudo spctl --master-enable, затем «Конфиденциальность и безопасность» → разрешать программы из App Store и от проверенных разработчиков."))
        let fv = Shell.run("/usr/bin/fdesetup", ["status"])
        out.append(.init(id: "filevault", title: "FileVault (шифрование диска)",
                         state: fv.contains("On") ? .ok : .warn, detail: fv.contains("On") ? "Включён" : "Выключен",
                         advice: "Системные настройки → «Конфиденциальность и безопасность» → FileVault → «Включить». Без него данные читаются с диска без пароля."))
        let fw = Shell.run("/usr/libexec/ApplicationFirewall/socketfilterfw", ["--getglobalstate"]).lowercased()
        let stealth = Shell.run("/usr/libexec/ApplicationFirewall/socketfilterfw", ["--getstealthmode"]).lowercased()
        out.append(.init(id: "firewall", title: "Брандмауэр",
                         state: fw.contains("enabled") ? .ok : .warn,
                         detail: (fw.contains("enabled") ? "Включён" : "Выключен") + (stealth.contains("on") || stealth.contains("enabled") ? ", режим невидимости" : ""),
                         advice: "Системные настройки → «Сеть» → «Брандмауэр» → включить."))
        let xp = "/Library/Apple/System/Library/CoreServices/XProtect.bundle"
        let xpVersion = Bundle(path: xp)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        let xpDate = (try? FileManager.default.attributesOfItem(atPath: xp + "/Contents/Info.plist"))?[.modificationDate] as? Date
        let days = xpDate.map { Int(Date().timeIntervalSince($0) / 86400) } ?? 999
        out.append(.init(id: "xprotect", title: "XProtect (встроенный антивирус)",
                         state: xpVersion == nil ? .unknown : (days <= 45 ? .ok : .warn),
                         detail: xpVersion.map { "Версия \($0), обновлён \(days) дн. назад" } ?? "Не найден",
                         advice: "Обновляется сам вместе с «Обновлениями системы». Если давно не обновлялся — проверьте автоматические обновления."))
        let su = UserDefaults(suiteName: "/Library/Preferences/com.apple.SoftwareUpdate")
        let critical = su?.object(forKey: "CriticalUpdateInstall") as? Bool ?? true
        let config = su?.object(forKey: "ConfigDataInstall") as? Bool ?? true
        out.append(.init(id: "updates", title: "Автоустановка обновлений безопасности",
                         state: critical && config ? .ok : .warn, detail: critical && config ? "Включена" : "Выключена",
                         advice: "Системные настройки → «Основные» → «Обновление ПО» → «Автоматические обновления» → включить обновления безопасности."))
        let net = Shell.run("/usr/sbin/netstat", ["-an", "-p", "tcp"])
        let listens = net.components(separatedBy: "\n").filter { $0.contains("LISTEN") }
        let ssh = listens.contains { $0.contains(".22 ") || $0.contains(":22 ") }
        let vnc = listens.contains { $0.contains(".5900 ") }
        out.append(.init(id: "remote", title: "Удалённый доступ (SSH, общий экран)",
                         state: ssh || vnc ? .warn : .ok,
                         detail: [ssh ? "SSH открыт" : nil, vnc ? "общий экран открыт" : nil].compactMap { $0 }.joined(separator: ", ").ifEmpty("Закрыт"),
                         advice: "Если не пользуетесь: Системные настройки → «Основные» → «Общий доступ» → выключить «Удалённый вход» и «Общий экран»."))
        let agents = SecurityModel.unsignedAutostart()
        out.append(.init(id: "autostart", title: "Автозапуск без подписи",
                         state: agents.isEmpty ? .ok : .warn,
                         detail: agents.isEmpty ? "Все агенты и службы подписаны" : agents.joined(separator: ", "),
                         advice: "Откройте «Оптимизация» → «Автозапуск» и проверьте незнакомые пункты."))
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        out.append(.init(id: "macos", title: "Версия macOS", state: .ok, detail: os, advice: ""))
        return out
    }

    nonisolated static func unsignedAutostart() -> [String] {
        var bad: [String] = []
        for dir in [NSHomeDirectory() + "/Library/LaunchAgents", "/Library/LaunchAgents", "/Library/LaunchDaemons"] {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where name.hasSuffix(".plist") {
                let d = NSDictionary(contentsOfFile: dir + "/" + name) as? [String: Any] ?? [:]
                guard let prog = (d["Program"] as? String) ?? (d["ProgramArguments"] as? [String])?.first else { continue }
                let s = OptimizeModel.signer(prog)
                if s == "без подписи" || s == "файл не найден" { bad.append(d["Label"] as? String ?? name) }
            }
        }
        return bad
    }

    // MARK: App signatures

    func checkApps() {
        appsLoading = true
        Task.detached(priority: .utility) {
            let list = AppLibrary.scan()
            var out: [AppSignature] = []
            await withTaskGroup(of: AppSignature.self) { group in
                var it = list.makeIterator()
                for _ in 0..<3 { if let a = it.next() { group.addTask { SecurityModel.signature(a) } } }
                while let r = await group.next() {
                    out.append(r)
                    if let a = it.next() { group.addTask { SecurityModel.signature(a) } }
                }
            }
            let sorted = out.sorted { ($0.risky ? 0 : 1, $0.name) < ($1.risky ? 0 : 1, $1.name) }
            await MainActor.run { self.apps = sorted; self.appsLoading = false }
        }
    }

    nonisolated static func signature(_ app: InstalledApp) -> AppSignature {
        let signer = OptimizeModel.signer(app.path + "/Contents/MacOS/" + app.executable)
        let out = Shell.run("/usr/sbin/spctl", ["-a", "-t", "exec", "-vv", app.path])
        let verdict: String
        var risky = false
        if out.contains("accepted") {
            verdict = out.contains("Notarized") ? "нотаризована Apple" : (out.contains("App Store") ? "из App Store" : "принята Gatekeeper")
        } else if out.contains("rejected") {
            verdict = "отклонена Gatekeeper"
            risky = app.bundleID != "local.molegui"
        } else {
            verdict = "не проверена"
        }
        if signer == "без подписи" { risky = app.bundleID != "local.molegui" }
        return AppSignature(path: app.path, name: app.name, signer: app.bundleID == "local.molegui" ? "своя сборка (ad-hoc)" : signer,
                            verdict: verdict, risky: risky)
    }

    // MARK: Risky downloads

    nonisolated static let riskyExtensions: Set<String> = ["dmg", "iso", "pkg", "mpkg", "app", "zip", "command", "sh", "scpt", "terminal", "jar"]

    nonisolated static func scanDownloads() -> [DownloadItem] {
        let dir = NSHomeDirectory() + "/Downloads"
        var out: [DownloadItem] = []
        for name in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] {
            let ext = (name as NSString).pathExtension.lowercased()
            guard riskyExtensions.contains(ext) else { continue }
            let path = dir + "/" + name
            let attrs = try? FileManager.default.attributesOfItem(atPath: path)
            let size = ext == "app" ? AppLibrary.size(of: path) : Int64((attrs?[.size] as? NSNumber)?.int64Value ?? 0)
            let q = getxattr(path, "com.apple.quarantine", nil, 0, 0, 0) > 0
            out.append(DownloadItem(path: path, size: size, date: attrs?[.modificationDate] as? Date ?? Date(), quarantined: q))
        }
        return out.sorted { $0.size > $1.size }
    }

    func trashSelected() {
        let paths = Array(selectedDownloads)
        AppDelegate.shared?.watchers.suppressTrash()
        let result = Trash.move(paths, reason: "Mole GUI перемещает загрузки в Корзину.")
        message = "В Корзину: \(Fmt.items(result.moved.count))." + (result.failed.isEmpty ? "" : " Не удалось: \(result.failed.count).")
        selectedDownloads = []
        refresh()
    }
}

extension String {
    func ifEmpty(_ s: String) -> String { isEmpty ? s : self }
}

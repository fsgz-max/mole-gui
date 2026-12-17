import AppKit
import UserNotifications
import IOKit.ps

/// Background helpers that run while the app sits in the menu bar:
/// new autostart items, apps dropped into the Trash, scheduled cleanup preview.
@MainActor
final class Watchers: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    private let d = Prefs.shared
    @Published var watchAutostart: Bool { didSet { d.set(watchAutostart, forKey: "watch.autostart"); changed() } }
    @Published var watchTrash: Bool { didSet { d.set(watchTrash, forKey: "watch.trash"); changed() } }
    @Published var scheduleDays: Int { didSet { d.set(scheduleDays, forKey: "schedule.days"); changed() } }
    @Published var lastScan: Date? { didSet { d.set(lastScan, forKey: "schedule.last") } }
    @Published var lastScanResult: String? { didSet { d.set(lastScanResult, forKey: "schedule.result") } }
    /// Re-runs the cleanup preview every few hours on mains power, so «Обзор» and «Очистка» open with fresh numbers.
    @Published var quietPreview: Bool { didSet { d.set(quietPreview, forKey: "schedule.quietPreview"); changed() } }
    static let quietEvery: TimeInterval = 3 * 3600

    private var sources: [DispatchSourceFileSystemObject] = []
    private var trashKnown = Set<String>()
    private var suppressTrashUntil = Date.distantPast
    private var scheduleTimer: Timer?

    nonisolated static let autostartDirs = [NSHomeDirectory() + "/Library/LaunchAgents", "/Library/LaunchAgents", "/Library/LaunchDaemons"]
    static let trashDir = NSHomeDirectory() + "/.Trash"

    override init() {
        watchAutostart = d.object(forKey: "watch.autostart") as? Bool ?? true
        watchTrash = d.object(forKey: "watch.trash") as? Bool ?? true
        scheduleDays = d.object(forKey: "schedule.days") as? Int ?? 7
        lastScan = d.object(forKey: "schedule.last") as? Date
        lastScanResult = d.string(forKey: "schedule.result")
        quietPreview = d.object(forKey: "schedule.quietPreview") as? Bool ?? true
        super.init()
    }

    private var reloading = false

    /// In the window app a change goes to the agent, which does the watching; in the agent it applies at once.
    private func changed() {
        guard !reloading else { return }
        if Role.isAgent { restart() } else { Prefs.post(Prefs.settingsChanged) }
    }

    /// In the agent: take the switches the window app just saved.
    func reload() {
        Prefs.refresh()
        reloading = true
        watchAutostart = d.object(forKey: "watch.autostart") as? Bool ?? true
        watchTrash = d.object(forKey: "watch.trash") as? Bool ?? true
        scheduleDays = d.object(forKey: "schedule.days") as? Int ?? 7
        quietPreview = d.object(forKey: "schedule.quietPreview") as? Bool ?? true
        lastScan = d.object(forKey: "schedule.last") as? Date
        lastScanResult = d.string(forKey: "schedule.result")
        reloading = false
        restart()
    }

    func start() {
        UNUserNotificationCenter.current().delegate = self
        if watchAutostart || watchTrash || scheduleDays > 0 {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
        restart()
        scheduleTimer?.invalidate()
        scheduleTimer = Timer.scheduledTimer(withTimeInterval: 1800, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.runScheduledScanIfDue(); self?.refreshPreviewIfDue() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 120) { [weak self] in
            self?.runScheduledScanIfDue()
            self?.refreshPreviewIfDue()
        }
    }

    private func restart() {
        sources.forEach { $0.cancel() }
        sources = []
        if watchAutostart {
            if d.stringArray(forKey: "watch.autostartKnown") == nil { d.set(Array(Self.autostartFiles()), forKey: "watch.autostartKnown") }
            for dir in Self.autostartDirs { watch(dir) { [weak self] in self?.autostartChanged() } }
        }
        if watchTrash {
            trashKnown = Set((try? FileManager.default.contentsOfDirectory(atPath: Self.trashDir)) ?? [])
            watch(Self.trashDir) { [weak self] in self?.trashChanged() }
        }
    }

    private func watch(_ dir: String, _ handler: @escaping () -> Void) {
        let fd = open(dir, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        src.setEventHandler { handler() }
        src.setCancelHandler { close(fd) }
        src.resume()
        sources.append(src)
    }

    // MARK: Autostart

    static func autostartFiles() -> Set<String> {
        var out = Set<String>()
        for dir in autostartDirs {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where name.hasSuffix(".plist") {
                out.insert(dir + "/" + name)
            }
        }
        return out
    }

    private func autostartChanged() {
        let now = Self.autostartFiles()
        let known = Set(d.stringArray(forKey: "watch.autostartKnown") ?? [])
        for path in now.subtracting(known).sorted() {
            let dict = NSDictionary(contentsOfFile: path) as? [String: Any] ?? [:]
            let program = (dict["Program"] as? String) ?? (dict["ProgramArguments"] as? [String])?.first ?? "?"
            notify(id: "autostart.\(path)", title: "Новый объект автозапуска",
                   body: "\(dict["Label"] as? String ?? (path as NSString).lastPathComponent)\n\(Fmt.shortPath(program)) · \(OptimizeModel.signer(program))",
                   info: ["action": "autostart"])
        }
        d.set(Array(now), forKey: "watch.autostartKnown")
    }

    // MARK: Trash (Pearcleaner's "Sentinel")

    /// Our own uninstall moves apps to the Trash too: no "find leftovers" prompt for those.
    func suppressTrash(seconds: Double = 60) {
        if Role.isAgent { suppressTrashUntil = Date().addingTimeInterval(seconds) } else { Prefs.post(Prefs.suppressTrash) }
    }

    private func trashChanged() {
        let now = Set((try? FileManager.default.contentsOfDirectory(atPath: Self.trashDir)) ?? [])
        let added = now.subtracting(trashKnown)
        trashKnown = now
        guard Date() > suppressTrashUntil else { return }
        for name in added where name.contains(".app") {
            let plist = Self.trashDir + "/" + name + "/Contents/Info.plist"
            let info = NSDictionary(contentsOfFile: plist) as? [String: Any] ?? [:]
            let app = (info["CFBundleName"] as? String) ?? (name as NSString).deletingPathExtension
            notify(id: "trash.\(name)", title: "«\(app)» в Корзине",
                   body: "Найти и убрать её остатки: настройки, кэши, журналы? Нажмите, чтобы открыть Mole GUI.",
                   info: ["action": "trash", "bundleID": info["CFBundleIdentifier"] as? String ?? ""])
        }
    }

    // MARK: Scheduled cleanup preview

    var nextScan: Date? {
        guard scheduleDays > 0 else { return nil }
        return (lastScan ?? .distantPast).addingTimeInterval(Double(scheduleDays) * 86400)
    }

    /// Runs `mo clean --dry-run` when due and on mains power; only notifies, never deletes.
    func runScheduledScanIfDue(force: Bool = false) {
        guard force || (scheduleDays > 0 && (nextScan ?? .distantFuture) <= Date()) else { return }
        guard force || Self.onACPower else { return }
        guard force || !Self.windowAppRunning else { return }
        _ = try? Whitelist.ensureProtected()
        Task {
            let out = await MoleJob(args: ["clean", "--dry-run"]).run()
            let line = out.stdout.components(separatedBy: "\n").map { Ansi.strip($0) }.first { $0.contains("Potential space:") } ?? ""
            let size = line.replacingOccurrences(of: "Potential space:", with: "").components(separatedBy: "·").first?
                .trimmingCharacters(in: .whitespaces) ?? ""
            let bytes = Fmt.parseMoleSize(size) ?? 0
            self.lastScan = Date()
            self.lastScanResult = bytes > 0 ? Fmt.bytes(bytes) : "нечего чистить"
            AppDelegate.shared?.clean.lastSummary = CleanParser.lastLedgerSummary()
            if bytes > 200_000_000 {
                self.notify(id: "schedule", title: "Можно освободить \(Fmt.bytes(bytes))",
                            body: "Плановая проверка Mole: кэши, журналы и Корзина. Ничего не удалено — откройте «Очистку», чтобы посмотреть.",
                            info: ["action": "clean"])
            }
        }
    }

    static var onACPower: Bool {
        let source = IOPSGetProvidingPowerSourceType(IOPSCopyPowerSourcesInfo().takeRetainedValue())?.takeUnretainedValue() as String?
        return source == kIOPSACPowerValue
    }

    /// Quiet preview: the same `mo clean --dry-run` as the button, without a notification.
    /// Skipped while the user is choosing what to clean (unchecked boxes would be lost) or Mole is busy.
    /// The window app reads Mole's preview list while you work with it: the agent never runs a preview then.
    static var windowAppRunning: Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: Prefs.appDomain).contains { !$0.isTerminated }
    }

    /// Runs in the agent while the window app is closed; the app shows the result («Можно освободить») when opened.
    func refreshPreviewIfDue() {
        guard quietPreview, Self.onACPower, !Self.windowAppRunning, !Whitelist.busy else { return }
        if let date = CleanParser.lastLedgerSummary()?.date, Date().timeIntervalSince(date) < Self.quietEvery { return }
        guard !Whitelist.cleanRunning() else { return }
        _ = try? Whitelist.ensureProtected()
        Task { _ = await MoleJob(args: ["clean", "--dry-run"]).run() }
    }

    // MARK: Notifications

    func notify(id: String, title: String, body: String, info: [String: String]) {
        Self.post(id: id, title: title, body: body, info: info)
    }

    nonisolated static func post(id: String, title: String, body: String, info: [String: String]) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.userInfo = info
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: c, trigger: nil))
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let info = response.notification.request.content.userInfo
        let action = info["action"] as? String ?? ""
        let link = info["url"] as? String
        Task { @MainActor in
            switch action {
            case "trash": AppBridge.openOrphans()
            case "autostart": AppBridge.showMain(.optimize)
            case "menubar": AppBridge.showSettings(.general)
            case "clean": AppBridge.showMain(.clean)
            case "update":
                if let s = link, let u = URL(string: s) {
                    NSWorkspace.shared.open(u)
                }
            default: AppBridge.showMain(.overview)
            }
        }
        completionHandler()
    }
}

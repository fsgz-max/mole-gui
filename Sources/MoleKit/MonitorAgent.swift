import AppKit
import Combine

/// Mole GUI Monitor: the menu-bar indicators, notifications and background checks in their own small process.
/// It lives inside the app bundle (Contents/Library/LoginItems), keeps running after the window is closed,
/// and a crash in the window (or in a sensor reader here) no longer takes the other down.
public enum MonitorAgent {
    @MainActor public static func run() {
        Role.isAgent = true
        // The same interface language as the window app (its choice lives in the app's preferences).
        if let langs = Prefs.shared.array(forKey: "AppleLanguages") {
            UserDefaults.standard.set(langs, forKey: "AppleLanguages")
        } else {
            UserDefaults.standard.removeObject(forKey: "AppleLanguages")
        }
        let app = NSApplication.shared
        let delegate = AgentDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AgentDelegate: NSObject, NSApplicationDelegate {
    static weak var shared: AgentDelegate?
    let settings = MonitorSettings()
    lazy var monitor = SystemMonitor(settings: settings)
    let watchers = Watchers()
    let updates = UpdateChecker()
    private(set) var menuBar: MenuBarController?
    private let hotKey = HotKey()
    private var bag: Set<AnyCancellable> = []
    private var observers: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        AgentDelegate.shared = self
        // One agent at a time (a test build next to the installed app must not double the menu bar).
        let me = ProcessInfo.processInfo.processIdentifier
        if NSRunningApplication.runningApplications(withBundleIdentifier: Prefs.agentBundleID)
            .contains(where: { $0.processIdentifier != me && !$0.isTerminated }) {
            NSApp.terminate(nil)
            return
        }
        monitor.start()
        menuBar = MenuBarController(monitor: monitor, settings: settings)
        watchers.start()
        updates.start()
        HotKey.action = { AppBridge.showMain(.overview) }
        hotKey.enable(settings.hotkey)
        settings.$hotkey.dropFirst().sink { [weak self] on in self?.hotKey.enable(on) }.store(in: &bag)

        let center = DistributedNotificationCenter.default()
        func on(_ name: Notification.Name, _ f: @escaping @MainActor (AgentDelegate) -> Void) {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in if let self { f(self) } }
            })
        }
        on(Prefs.settingsChanged) { $0.settings.reload(); $0.watchers.reload(); $0.updates.reload() }
        on(Prefs.agentQuit) { _ in NSApp.terminate(nil) }
        on(Prefs.suppressTrash) { $0.watchers.suppressTrash() }
        // Diagnostics: where the menu-bar items are, written to Application Support/MoleGUI/agent-report.txt.
        on(Notification.Name("local.molegui.report")) { agent in
            let text = (agent.menuBar?.report() ?? "no menu bar") + "\ninterval=\(agent.settings.interval) combined=\(agent.settings.combined)\n"
            try? text.write(to: Whitelist.supportDir.appendingPathComponent("agent-report.txt"), atomically: true, encoding: .utf8)
        }

        // Developer checks of the menu bar.
        if let name = LaunchOptions.value("--open-popover"), let m = MonitorModule(rawValue: name) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                NSApp.activate(ignoringOtherApps: true)   // a click on the item does this; a flag has to
                self.menuBar?.show(m)
            }
        }
        // Developer measurement: own CPU time over 20 s with a popup open (or none), checked from inside.
        if let what = LaunchOptions.value("--measure") {
            Task { @MainActor in
                if let m = MonitorModule(rawValue: what) {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    NSApp.activate(ignoringOtherApps: true)
                    self.menuBar?.show(m)
                }
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if let shot = ProcessInfo.processInfo.environment["MOLEGUI_SHOT"] { self.menuBar?.popoverPicture(to: shot) }
                let a = Self.cpuSplit()
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                let b = Self.cpuSplit()
                let shown = self.menuBar?.report().contains("shown") ?? false
                let line = String(format: "%@ popup=%@ cpu=%.1f%% (user %.1f%%, system %.1f%%)\n", what, shown ? "open" : "closed",
                                  (b.user - a.user + b.system - a.system) / 20 * 100, (b.user - a.user) / 20 * 100, (b.system - a.system) / 20 * 100)
                print(line, terminator: "")
                fflush(stdout)
                NSApp.terminate(nil)
            }
        }
        if LaunchOptions.has("--check-statusitems") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                print(self.menuBar?.report() ?? "no menu bar")
                fflush(stdout)
                NSApp.terminate(nil)
            }
        }
    }

    static func cpuSeconds() -> Double { cpuSplit().user + cpuSplit().system }

    static func cpuSplit() -> (user: Double, system: Double) {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        return (Double(u.ru_utime.tv_sec) + Double(u.ru_utime.tv_usec) / 1_000_000,
                Double(u.ru_stime.tv_sec) + Double(u.ru_stime.tv_usec) / 1_000_000)
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor.saveHistory()
        monitor.longHistory.save()
    }
}

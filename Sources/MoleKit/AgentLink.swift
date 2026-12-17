import AppKit

/// Two processes share this code: the window app (Mole GUI) and the menu-bar agent (Mole GUI Monitor),
/// which lives inside the app bundle at Contents/Library/LoginItems and keeps running when the window is closed.
enum Role {
    /// Set once at start-up by `MonitorAgent.run()`.
    nonisolated(unsafe) static var isAgent = false
}

enum Prefs {
    static let appDomain = "local.molegui"
    static let agentBundleID = "local.molegui.monitor"

    /// The app's preferences. The agent reads and writes the same domain, so a setting changed in the window
    /// is what the menu bar uses.
    nonisolated(unsafe) static let shared: UserDefaults = {
        if Bundle.main.bundleIdentifier == appDomain { return .standard }
        return UserDefaults(suiteName: appDomain) ?? .standard
    }()

    static let settingsChanged = Notification.Name("local.molegui.settingsChanged")
    static let agentQuit = Notification.Name("local.molegui.agentQuit")
    static let suppressTrash = Notification.Name("local.molegui.suppressTrash")

    static func post(_ name: Notification.Name) {
        DistributedNotificationCenter.default().postNotificationName(name, object: nil, userInfo: nil, deliverImmediately: true)
    }

    /// Re-read values another process wrote.
    static func refresh() { CFPreferencesAppSynchronize(appDomain as CFString) }
}

@MainActor
enum AgentControl {
    /// Mole GUI.app/Contents/Library/LoginItems/Mole GUI Monitor.app
    static var bundleURL: URL? {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Library/LoginItems/Mole GUI Monitor.app")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    static var running: NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: Prefs.agentBundleID).first { !$0.isTerminated }
    }

    static func ensureRunning() {
        guard running == nil, let url = bundleURL else { return }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = false
        cfg.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: url, configuration: cfg)
    }

    static func quit() { Prefs.post(Prefs.agentQuit) }

    /// After a language change: the agent starts again with the new language.
    static func restart() {
        quit()
        Task {
            for _ in 0..<20 where running != nil { try? await Task.sleep(nanoseconds: 150_000_000) }
            ensureRunning()
        }
    }

    // MARK: From the agent to the window app

    /// The app bundle that contains this agent.
    static var mainAppURL: URL {
        Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    static func openApp(_ link: String) {
        guard let url = URL(string: "molegui://" + link) else { return }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.open([url], withApplicationAt: mainAppURL, configuration: cfg)
    }
}

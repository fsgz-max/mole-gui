import AppKit

/// «Освободить память»: close everything the user does not need, keep macOS, its utilities and security software.
struct FreeItem: Identifiable, Hashable {
    enum Kind: Int { case app = 0, menuBar = 1, background = 2 }
    let id: String               // bundle path, or "proc:<name>" for a background process
    let name: String
    let bundlePath: String?
    let bundleID: String?
    let kind: Kind
    var bytes: UInt64
    var pids: [pid_t]
    let warning: String?
    let defaultOn: Bool
    var keepKey: String { bundleID ?? id }
}

enum FreeStage: Equatable {
    case plan
    case closing(waiting: [String], timedOut: Bool)
    case purging
    case done(before: MemorySample, after: MemorySample, closed: Int, purge: String?)

    static func == (a: FreeStage, b: FreeStage) -> Bool {
        switch (a, b) {
        case (.plan, .plan), (.purging, .purging): return true
        case let (.closing(w1, t1), .closing(w2, t2)): return w1 == w2 && t1 == t2
        case let (.done(_, a1, c1, p1), .done(_, a2, c2, p2)): return a1.used == a2.used && c1 == c2 && p1 == p2
        default: return false
        }
    }
}

enum FreeMemory {
    static let keepDefaultsKey = "memory.keep"
    static var keep: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: keepDefaultsKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue).sorted(), forKey: keepDefaultsKey) }
    }

    /// Security tools protect the Mac; they are never offered for closing.
    static let securityHints = ["Malwarebytes", "LuLu", "BlockBlock", "KnockKnock", "Little Snitch", "Objective-See", "1Password", "Bitwarden", "KeePass"]
    /// Closing a terminal stops the commands running in it.
    static let terminals: Set<String> = ["com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty", "net.kovidgoyal.kitty",
                                         "org.alacritty", "com.github.wez.wezterm", "co.zeit.hyper"]

    enum Decision: Equatable { case skip, offer(kind: FreeItem.Kind, defaultOn: Bool, warning: String?) }

    /// What to do with one running app. Pure, so it is tested.
    static func classify(path: String, regular: Bool, bundleID: String?, name: String, selfPath: String, keep: Set<String>) -> Decision {
        // This app (any copy of it: the installed one and a test build share the bundle ID).
        if path == selfPath || bundleID == "local.molegui" { return .skip }
        // The system and its utilities: Finder, Dock, Control Center, Terminal, Activity Monitor…
        if path.hasPrefix("/System/Library/") || path.hasPrefix("/System/Applications/Utilities/") || path.hasPrefix("/Library/Apple/") || path.hasPrefix("/usr/") {
            return .skip
        }
        // Apple's own background agents (Siri and the like) stay; Apple apps in /System/Applications may be closed.
        if !regular && path.hasPrefix("/System/") { return .skip }
        if securityHints.contains(where: { path.contains($0) || name.contains($0) }) { return .skip }
        // A helper inside another app goes away with that app.
        if let root = MemoryDoctor.bundleRoot(path), root != path { return .skip }
        let kept = keep.contains(bundleID ?? path)
        if bundleID == "com.anthropic.claudefordesktop" {
            return .offer(kind: .app, defaultOn: false, warning: "Закроется и Claude Code: разговор в нём прервётся.")
        }
        if let id = bundleID, terminals.contains(id) {
            return .offer(kind: .app, defaultOn: false, warning: "Команды, запущенные в терминале, остановятся.")
        }
        if !regular { return .offer(kind: .menuBar, defaultOn: false, warning: nil) }
        return .offer(kind: .app, defaultOn: !kept, warning: nil)
    }

    @MainActor
    static func plan(consumers: [MemoryConsumer]) -> [FreeItem] {
        let selfPath = Bundle.main.bundleURL.path
        let keep = self.keep
        var items: [String: FreeItem] = [:]
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy != .prohibited {
            guard let path = app.bundleURL?.path else { continue }
            let name = app.localizedName ?? (path as NSString).lastPathComponent
            guard case let .offer(kind, on, warning) = classify(path: path, regular: app.activationPolicy == .regular,
                                                                 bundleID: app.bundleIdentifier, name: name, selfPath: selfPath, keep: keep) else { continue }
            let c = consumers.first { $0.bundlePath == path }
            items[path] = FreeItem(id: path, name: name, bundlePath: path, bundleID: app.bundleIdentifier, kind: kind,
                                   bytes: c?.bytes ?? 0, pids: c?.pids ?? [app.processIdentifier], warning: warning, defaultOn: on)
        }
        for c in consumers where c.closable && MemoryDoctor.safeToEnd.contains(c.name) && items[c.id] == nil {
            items[c.id] = FreeItem(id: c.id, name: c.name, bundlePath: c.bundlePath, bundleID: nil, kind: .background,
                                   bytes: c.bytes, pids: c.pids, warning: nil, defaultOn: true)
        }
        return items.values.sorted { ($0.kind.rawValue, -Int64($0.bytes)) < ($1.kind.rawValue, -Int64($1.bytes)) }
    }

    /// «Занято» after closing, roughly: what the closed apps hold (their compressed data included) goes away.
    static func estimatePercent(_ m: MemorySample, freeing bytes: UInt64) -> Int {
        guard m.total > 0 else { return 0 }
        let left = m.used > bytes ? m.used - bytes : 0
        return Int((Double(left) / Double(m.total) * 100).rounded())
    }

    /// `purge` runs as root through macOS's own password dialog; the password never reaches this app.
    static func runPurge() async -> (ok: Bool, cancelled: Bool, error: String) {
        await Task.detached(priority: .userInitiated) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            p.arguments = ["-e", "do shell script \"/usr/sbin/purge\" with prompt \"Mole GUI сбрасывает кэш файлов в памяти (команда purge).\" with administrator privileges"]
            let err = Pipe()
            p.standardError = err
            p.standardOutput = FileHandle.nullDevice
            var status: Int32 = -1
            if (try? p.run()) != nil { p.waitUntilExit(); status = p.terminationStatus }
            let text = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return (status == 0, text.contains("-128"), text)
        }.value
    }
}

extension OptimizeModel {
    var freeSelected: [FreeItem] { freeItems.filter { freeChecked.contains($0.id) } }
    var freeSelectedBytes: UInt64 { freeSelected.reduce(0) { $0 + $1.bytes } }

    /// Fresh numbers, then the list with the usual choices ticked.
    func openFree() {
        freeStage = .plan
        freeShown = true
        refreshMemory {
            self.freeItems = FreeMemory.plan(consumers: self.consumers)
            self.freeChecked = Set(self.freeItems.filter(\.defaultOn).map(\.id))
        }
    }

    func closeFreePanel() {
        freeCancel = true
        freeShown = false
        freeStage = .plan
    }

    /// Closes what is ticked (like ⌘Q), waits for apps that ask about unsaved documents,
    /// then, if chosen, drops the file cache through macOS's password dialog.
    func runFree() {
        let chosen = freeSelected
        guard !chosen.isEmpty || freePurge else { return }
        if freeRemember {
            var keep = FreeMemory.keep
            for item in freeItems where item.kind != .background && item.warning == nil {
                if freeChecked.contains(item.id) { keep.remove(item.keepKey) } else { keep.insert(item.keepKey) }
            }
            FreeMemory.keep = keep
        }
        freeCancel = false
        let before = MemoryReader.read() ?? memory
        freeBefore = before
        for item in chosen {
            let apps = NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.path == item.bundlePath && item.bundlePath != nil }
            if item.kind != .background && !apps.isEmpty {
                apps.forEach { _ = $0.terminate() }
            } else {
                item.pids.forEach { Darwin.kill($0, SIGTERM) }
            }
        }
        freeStage = .closing(waiting: chosen.map(\.name), timedOut: false)
        Task {
            var waiting = chosen
            for _ in 0..<30 {
                try? await Task.sleep(nanoseconds: 500_000_000)
                if self.freeCancel { return }
                waiting = waiting.filter { self.stillRunning($0) }
                self.freeStage = .closing(waiting: waiting.map(\.name), timedOut: false)
                if waiting.isEmpty { break }
            }
            if !waiting.isEmpty {
                self.freeStage = .closing(waiting: waiting.map(\.name), timedOut: true)
                return      // the user decides: force quit or go on without them
            }
            await self.finishFree(before: before, closed: chosen.count)
        }
    }

    func stillRunning(_ item: FreeItem) -> Bool {
        if item.kind == .background { return item.pids.contains { Darwin.kill($0, 0) == 0 } }
        return NSWorkspace.shared.runningApplications.contains { $0.bundleURL?.path == item.bundlePath && !$0.isTerminated }
    }

    /// After the wait: force quit the apps that are still open, or leave them and go on.
    func continueFree(force: Bool) {
        let before = freeBefore
        let chosen = freeSelected
        if force {
            for item in chosen where stillRunning(item) {
                NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.path == item.bundlePath }.forEach { _ = $0.forceTerminate() }
                if item.kind == .background { item.pids.forEach { Darwin.kill($0, SIGKILL) } }
            }
        }
        Task {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            await self.finishFree(before: before, closed: chosen.filter { !self.stillRunning($0) }.count)
        }
    }

    func finishFree(before: MemorySample, closed: Int) async {
        var purgeNote: String?
        if freePurge {
            freeStage = .purging
            let r = await FreeMemory.runPurge()
            purgeNote = r.ok ? "Кэш файлов сброшен." : (r.cancelled ? "Кэш файлов не сброшен: пароль не введён." : "Кэш файлов не сброшен: \(r.error)")
        }
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        if freeCancel { return }
        let after = MemoryReader.read() ?? memory
        freeStage = .done(before: before, after: after, closed: closed, purge: purgeNote)
        refreshMemory()
        refreshApps()
    }
}

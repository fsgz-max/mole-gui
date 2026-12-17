import AppKit

/// Launch arguments used to open a given screen and save a picture of the window
/// (for checking the interface without screen-recording permission), e.g.
///   MoleGUI --screen clean --scan --snapshot /tmp/clean.png --snapshot-wait clean --quit
@MainActor
enum LaunchOptions {
    static var args: [String] { CommandLine.arguments }

    static func value(_ name: String) -> String? {
        guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    static func has(_ name: String) -> Bool { args.contains(name) }

    static func apply(app: AppState, clean: CleanModel, analyze: AnalyzeModel, uninstall: UninstallModel) {
        if let s = value("--screen"), let screen = Screen(rawValue: s) { app.screen = screen }
        if value("--screen") == "menubar" { app.screen = .settings; app.settingsTab = .menubar }
        if let t = value("--settings-tab"), let tab = SettingsTab.allCases.first(where: { "\($0)" == t }) { app.screen = .settings; app.settingsTab = tab }
        if has("--scan") { clean.startScan() }
        if has("--orphans") { uninstall.tab = .orphans }
        if has("--updates") { uninstall.tab = .updates }
        if has("--map") { analyze.mapMode = true }
        // Developer check: the setup screen in a given state (fresh, download, mole, tools, failed, done); nothing is installed.
        if let state = value("--setup-demo"), let setup = AppDelegate.shared?.setup {
            app.moleMissing = true
            setup.demo = true
            setup.brew = ["fresh", "download"].contains(state) ? nil : "/opt/homebrew/bin/brew"
            setup.mole = state == "done" ? "/opt/homebrew/bin/mo" : nil
            switch state {
            case "download": setup.step = .downloading(0.42); setup.log = ["Скачиваю Homebrew.pkg с github.com…"]
            case "mole": setup.step = .installingMole; setup.log = ["brew install mole", "==> Fetching mole", "==> Pouring mole--1.76.0.arm64_golden_gate.bottle.tar.gz"]
            case "tools": setup.step = .waitingForTools
            case "failed": setup.step = .failed("Homebrew не смог поставить Mole. Подробности — в журнале ниже.")
            case "done": setup.step = .done
            default: setup.step = .idle
            }
        }
        // Developer check: show the «Освободить память» plan. Nothing is closed without pressing its button.
        if has("--free-plan") { app.screen = .optimize; AppDelegate.shared?.optimize.openFree() }
        // Developer check of the closing itself on one app the developer opened (e.g. Calculator); no purge, nothing remembered.
        if let target = value("--free-test"), let opt = AppDelegate.shared?.optimize {
            app.screen = .optimize
            opt.openFree()
            Task {
                for _ in 0..<40 where opt.freeItems.isEmpty { try? await Task.sleep(nanoseconds: 250_000_000) }
                opt.freeChecked = Set(opt.freeItems.filter { $0.bundlePath == target }.map(\.id))
                opt.freePurge = false
                opt.freeRemember = false
                if !opt.freeChecked.isEmpty { opt.runFree() }
            }
        }
        if let t = value("--clean-tab"), let tab = MoleTab.allCases.first(where: { "\($0)" == t }) { AppDelegate.shared?.tools.tab = tab }
        if let t = value("--analyze-tab") {
            if t == "big" { analyze.tab = .big; analyze.bigMinMB = 100; analyze.scanBig() }
            if t == "dupes" { analyze.tab = .dupes; analyze.scanDupes() }
        }
        if has("--write-terminal-scripts") {
            TerminalLauncher.systemClean(excluding: [NSHomeDirectory() + "/Library/Caches/com.example.updater", NSHomeDirectory() + "/.Trash"])
            TerminalLauncher.uninstall(name: "O'Brien Test", dataFlag: "--keep-data")
            AppDelegate.shared?.quitForReal()
        }
        if let p = value("--analyze") { analyze.open(p == "all" ? nil : p) }
        if let file = value("--threat-report") {
            // Developer check of «Подозрительные места» on this Mac: plain text, then quit.
            Task.detached {
                let lines = ThreatScan.run().map { f in
                    "[\(f.level)] \(f.title) — \(f.location)\n    \(f.excerpt)\n    \(f.why)"
                }
                try? lines.joined(separator: "\n").write(toFile: file, atomically: true, encoding: .utf8)
                await MainActor.run { AppDelegate.shared?.quitForReal() }
            }
        }
        if let name = value("--uninstall-preview") {
            uninstall.load()
            Task {
                for _ in 0..<120 where uninstall.apps.isEmpty { try? await Task.sleep(nanoseconds: 500_000_000) }
                if let a = uninstall.apps.first(where: { $0.name == name }) { uninstall.selected = a }
            }
        }
        guard let out = value("--snapshot") else { return }
        let wait = value("--snapshot-wait") ?? "none"
        let extra = Double(value("--snapshot-delay") ?? "2") ?? 2
        Task {
            let deadline = Date().addingTimeInterval(240)
            while Date() < deadline && !ready(wait, clean: clean, analyze: analyze, uninstall: uninstall) {
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            if has("--confirm") && clean.phase == .preview { clean.showConfirm = true }
            if let n = value("--uncheck"), let scan = clean.scan {
                // Demo of partial selection: uncheck the first N groups of the selected category.
                let cat = scan.categories.first { $0.id == clean.selectedCategory }
                for g in (cat?.groups ?? []).prefix(Int(n) ?? 0) { clean.setGroup(g, on: false) }
            }
            try? await Task.sleep(nanoseconds: UInt64(extra * 1_000_000_000))
            Snapshotter.shared.capture(to: out)
            if has("--quit") {
                clean.showConfirm = false  // an open sheet would block quitting
                app.showIntro = false
                try? await Task.sleep(nanoseconds: 700_000_000)
                AppDelegate.shared?.quitForReal()
            }
        }
    }

    static func ready(_ what: String, clean: CleanModel, analyze: AnalyzeModel, uninstall: UninstallModel) -> Bool {
        switch what {
        case "clean": return clean.phase == .preview
        case "analyze": return !analyze.stack.isEmpty && analyze.loadingPath == nil
        case "uninstall": return !uninstall.files.isEmpty && !uninstall.scanning && uninstall.sizes.count > 5
        case "orphans": return !uninstall.orphansLoading && !uninstall.orphans.isEmpty
        case "optimize": return !(AppDelegate.shared?.optimize.tasks.isEmpty ?? true)
        case "big": return !analyze.bigLoading && !analyze.bigFiles.isEmpty
        case "dupes": return !analyze.dupesLoading
        case "security": return !(AppDelegate.shared?.security.loading ?? true) && !(AppDelegate.shared?.security.checks.isEmpty ?? true)
        case "brew": return !(AppDelegate.shared?.brew.loading ?? true) && AppDelegate.shared?.brew.checkedAt != nil
        case "apps": return !uninstall.apps.isEmpty
        default: return true
        }
    }
}

@MainActor
final class Snapshotter {
    static let shared = Snapshotter()
    weak var window: NSWindow?

    /// How tall the screen wants to be compared with the window. A layout bug that blows a header up to
    /// thousands of points (it happened) shows here long before anyone sees a blank window.
    func overflowReport() -> String? {
        guard let window, let content = window.contentView else { return nil }
        let limit = window.frame.height * 3
        var worst: (CGFloat, String)?
        // Everything inside a scroll view may be as tall as its list; the scroll view itself must fit.
        func walk(_ v: NSView, insideScroll: Bool) {
            let h = v.convert(v.bounds, to: nil).height
            if !insideScroll, h > limit, h > (worst?.0 ?? 0) { worst = (h, String(describing: type(of: v))) }
            v.subviews.forEach { walk($0, insideScroll: insideScroll || v is NSScrollView) }
        }
        walk(content, insideScroll: false)
        guard let worst else { return nil }
        return "LAYOUT OVERFLOW: \(worst.1) is \(Int(worst.0)) pt tall in a \(Int(window.frame.height)) pt window"
    }

    @discardableResult
    func capture(to path: String) -> Bool {
        if let problem = overflowReport() {
            FileHandle.standardError.write(Data((problem + "\n").utf8))
            try? problem.write(toFile: path + ".overflow.txt", atomically: true, encoding: .utf8)
        }
        guard let window, let view = window.contentView?.superview ?? window.contentView else { return false }
        guard var image = render(view) else { return false }
        // A confirmation sheet is its own window: draw it on top where macOS shows it.
        if let sheet = window.attachedSheet, let sheetView = sheet.contentView?.superview ?? sheet.contentView,
           let sheetImage = render(sheetView) {
            let scale = image.size.width / view.bounds.width
            let composed = NSImage(size: image.size)
            composed.lockFocus()
            image.draw(at: .zero, from: .zero, operation: .copy, fraction: 1)
            NSColor.black.withAlphaComponent(0.25).setFill()
            NSRect(origin: .zero, size: image.size).fill(using: .sourceAtop)
            let origin = NSPoint(x: (sheet.frame.minX - window.frame.minX) * scale,
                                 y: (sheet.frame.minY - window.frame.minY) * scale)
            sheetImage.draw(in: NSRect(origin: origin, size: NSSize(width: sheet.frame.width * scale, height: sheet.frame.height * scale)))
            composed.unlockFocus()
            image = composed
        }
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let data = rep.representation(using: .png, properties: [:]) else { return false }
        return (try? data.write(to: URL(fileURLWithPath: path))) != nil
    }

    private func render(_ view: NSView) -> NSImage? {
        let rect = view.bounds
        guard let rep = view.bitmapImageRepForCachingDisplay(in: rect) else { return nil }
        view.cacheDisplay(in: rect, to: rep)
        let img = NSImage(size: NSSize(width: rep.pixelsWide, height: rep.pixelsHigh))
        img.addRepresentation(rep)
        return img
    }
}

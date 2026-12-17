import AppKit
import SwiftUI
import Combine

/// One status item per enabled module, each with its own popover — what Stats does.
@MainActor
final class MenuBarController: NSObject, NSPopoverDelegate {
    let monitor: SystemMonitor
    let settings: MonitorSettings
    private var items: [MonitorModule: NSStatusItem] = [:]
    /// Combined mode (like Stats' "Combined modules"): one status item, widgets packed tightly.
    private var combinedItem: NSStatusItem?
    private var combinedModules: [MonitorModule] = []
    private var regions: [(MonitorModule, NSRect)] = []
    private var lastWanted: [MonitorModule] = []
    static let gap: CGFloat = 7
    private let popover = NSPopover()
    private var popoverModule: MonitorModule?
    private var bag: Set<AnyCancellable> = []

    init(monitor: SystemMonitor, settings: MonitorSettings) {
        self.monitor = monitor
        self.settings = settings
        super.init()
        // Closed by our own click monitors, so a click on another widget switches the popup in one click.
        popover.behavior = .applicationDefined
        popover.animates = true
        popover.delegate = self
        popover.appearance = NSAppearance(named: .darkAqua)
        monitor.onUpdate = { [weak self] in self?.refresh() }
        settings.objectWillChange
            .debounce(for: .milliseconds(150), scheduler: RunLoop.main)
            .sink { [weak self] in self?.rebuild() }
            .store(in: &bag)
        var lastInterval = settings.interval
        settings.objectWillChange
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] in
                guard let self, self.settings.interval != lastInterval else { return }
                lastInterval = self.settings.interval
                self.monitor.start()
            }
            .store(in: &bag)
        rebuild()
    }

    /// Status items are re-created in reverse order so they keep the module order left to right.
    func rebuild() {
        drawn = [:]
        let wanted = settings.shownModules
        if settings.combined {
            for item in items.values { NSStatusBar.system.removeStatusItem(item) }
            items = [:]
            combinedModules = wanted
            if wanted.isEmpty {
                if let c = combinedItem { NSStatusBar.system.removeStatusItem(c); combinedItem = nil }
            } else if combinedItem == nil {
                let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
                item.button?.target = self
                item.button?.action = #selector(clickedCombined(_:))
                item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
                item.autosaveName = "molegui.combined"
                combinedItem = item
            }
            refresh()
            return
        }
        if let c = combinedItem { NSStatusBar.system.removeStatusItem(c); combinedItem = nil; popover.performClose(nil) }
        if wanted == lastWanted && wanted.count == items.count {
            refresh()
            return
        }
        popover.performClose(nil)
        for item in items.values { NSStatusBar.system.removeStatusItem(item) }
        items = [:]
        lastWanted = wanted
        for m in wanted.reversed() {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.button?.target = self
            item.button?.action = #selector(clicked(_:))
            item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
            item.button?.identifier = NSUserInterfaceItemIdentifier(m.rawValue)
            item.button?.toolTip = m.title
            item.autosaveName = "molegui.\(m.rawValue)"
            items[m] = item
        }
        refresh()
    }

    private func order(_ m: MonitorModule) -> Int { settings.order.firstIndex(of: m) ?? 0 }

    func refresh() {
        if let item = combinedItem {
            let imgs = combinedModules.map { ($0, WidgetRenderer.image($0, style: settings.styleOf($0), monitor: monitor, settings: settings)) }
            let gap = CGFloat(settings.gap)
            let w = imgs.reduce(0) { $0 + $1.1.size.width } + gap * CGFloat(max(imgs.count - 1, 0))
            let h = WidgetRenderer.height
            var rs: [(MonitorModule, NSRect)] = []
            var x: CGFloat = 0
            for (m, img) in imgs {
                rs.append((m, NSRect(x: x, y: 0, width: img.size.width, height: h)))
                x += img.size.width + gap
            }
            regions = rs
            let backdrop = settings.backdrop, alpha = settings.backdropOpacity
            let composite = NSImage(size: NSSize(width: ceil(w), height: h), flipped: false) { rect in
                if backdrop {
                    NSColor.black.withAlphaComponent(alpha).setFill()
                    NSBezierPath(roundedRect: rect.insetBy(dx: 0, dy: 1), xRadius: 6, yRadius: 6).fill()
                }
                var x: CGFloat = 0
                for (_, img) in imgs { img.draw(in: NSRect(x: x, y: 0, width: img.size.width, height: h)); x += img.size.width + gap }
                return true
            }
            if changed("combined", composite) {
                item.button?.image = composite
                item.length = composite.size.width + 8
            }
        }
        for (m, item) in items {
            var img = WidgetRenderer.image(m, style: settings.styleOf(m), monitor: monitor, settings: settings)
            if settings.backdrop {
                let inner = img, alpha = settings.backdropOpacity
                img = NSImage(size: NSSize(width: inner.size.width + 6, height: inner.size.height), flipped: false) { rect in
                    NSColor.black.withAlphaComponent(alpha).setFill()
                    NSBezierPath(roundedRect: rect.insetBy(dx: 0, dy: 1), xRadius: 6, yRadius: 6).fill()
                    inner.draw(in: NSRect(x: 3, y: 0, width: inner.size.width, height: inner.size.height))
                    return true
                }
            }
            if changed(m.rawValue, img) {
                item.button?.image = img
                item.length = img.size.width + 6
            }
        }
    }

    /// Pixels last handed to each status item. The same picture again is not sent to the menu bar:
    /// every new image makes the WindowServer redraw the item.
    private var drawn: [String: Data] = [:]

    private func changed(_ key: String, _ img: NSImage) -> Bool {
        var rect = NSRect(origin: .zero, size: img.size)
        guard let cg = img.cgImage(forProposedRect: &rect, context: nil, hints: nil),
              let data = cg.dataProvider?.data as Data? else { return true }
        var sig = data
        withUnsafeBytes(of: (img.size.width, img.size.height)) { sig.append(contentsOf: $0) }
        if drawn[key] == sig { return false }
        drawn[key] = sig
        return true
    }

    /// Opens the popup of the widget under the pointer.
    /// Right click on a widget: open the app, its settings, or quit (there is no Dock icon to do it from).
    private func showContextMenu(_ sender: NSStatusBarButton) -> Bool {
        guard NSApp.currentEvent?.type == .rightMouseUp else { return false }
        closePopover()
        let menu = NSMenu()
        for (title, action) in [("Открыть Mole GUI", #selector(menuOpenApp)), ("Настройки строки меню…", #selector(menuOpenSettings))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Выключить показатели", action: #selector(menuQuit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.isFlipped ? sender.bounds.height + 4 : -4), in: sender)
        return true
    }

    @objc private func menuOpenApp() { AppBridge.showMain(.overview) }
    @objc private func menuOpenSettings() { AppBridge.showSettings(.menubar) }
    @objc private func menuQuit() { NSApp.terminate(nil) }

    @objc private func clickedCombined(_ sender: NSStatusBarButton) {
        if showContextMenu(sender) { return }
        guard let image = sender.image, let window = sender.window else { return }
        // The pointer's screen position is reliable for menu-bar clicks; event coordinates are not always.
        let inWindow = window.convertPoint(fromScreen: NSEvent.mouseLocation)
        let p = sender.convert(inWindow, from: nil)
        let imageX = (sender.bounds.width - image.size.width) / 2
        let x = p.x - imageX
        let hit = regions.min { abs($0.1.midX - x) < abs($1.1.midX - x) }
        guard let (m, r) = hit else { return }
        if popover.isShown && popoverModule == m { popover.performClose(nil); return }
        let anchor = NSRect(x: imageX + r.minX, y: 0, width: r.width, height: sender.bounds.height)
        show(m, from: sender, anchor: anchor)
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        if showContextMenu(sender) { return }
        guard let id = sender.identifier?.rawValue, let m = MonitorModule(rawValue: id) else { return }
        if popover.isShown && popoverModule == m { popover.performClose(nil); return }
        show(m, from: sender)
    }

    func show(_ m: MonitorModule, from button: NSStatusBarButton? = nil, anchor: NSRect? = nil) {
        guard let button = button ?? items[m]?.button ?? combinedItem?.button else { return }
        let switching = popover.isShown
        if switching && popover.contentViewController?.view.window != nil && lastButton !== button {
            popover.close()
        }
        lastButton = button
        popoverModule = m
        monitor.detailModule = m
        monitor.wantsProcesses = (m == .cpu || m == .ram)
        if monitor.wantsProcesses { monitor.sample() }
        let view = ModulePopover(module: m, monitor: monitor, settings: settings)
        if popover.isShown {
            popover.contentViewController = NSHostingController(rootView: view)
            popover.positioningRect = anchor ?? button.bounds
        } else {
            popover.contentViewController = NSHostingController(rootView: view)
            popover.show(relativeTo: anchor ?? button.bounds, of: button, preferredEdge: .minY)
        }
        popover.contentViewController?.view.window?.makeKey()
        startOutsideClickMonitors()
    }

    private weak var lastButton: NSStatusBarButton?
    private var clickMonitors: [Any] = []

    /// Clicks outside the popup and outside our status items close it; Esc too.
    private func startOutsideClickMonitors() {
        guard clickMonitors.isEmpty else { return }
        // Developer measurements keep the popup open while someone works on the Mac.
        if ProcessInfo.processInfo.environment["MOLEGUI_KEEP_POPOVER"] != nil { return }
        // On macOS 26+ a click on our own menu-bar item can also arrive as a "global" click: ignore those,
        // otherwise the popup starts closing and the click on another widget needs a second try.
        if let g = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.pointerOnOurItems() else { return }
                NSLog("MoleGUI popup: closed by outside click at %@", NSStringFromPoint(NSEvent.mouseLocation))
                self.closePopover()
            }
        }) { clickMonitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown], handler: { [weak self] e in
            guard let self else { return e }
            if e.type == .keyDown {
                if e.keyCode == 53 { self.closePopover(); return nil }
                return e
            }
            let ours = [self.combinedItem?.button?.window] + self.items.values.map { $0.button?.window }
            if e.window === self.popover.contentViewController?.view.window || ours.contains(where: { $0 === e.window })
                || self.pointerOnOurItems() { return e }
            self.closePopover()
            return e
        }) { clickMonitors.append(l) }
    }

    /// True when the pointer is over one of our status items or over the open popup.
    private func pointerOnOurItems() -> Bool {
        let p = NSEvent.mouseLocation
        var frames = ([combinedItem] + Array(items.values)).compactMap { $0?.button?.window?.frame }
        if let w = popover.contentViewController?.view.window { frames.append(w.frame) }
        return frames.contains { $0.insetBy(dx: -2, dy: -4).contains(p) }
    }

    private func stopOutsideClickMonitors() {
        clickMonitors.forEach { NSEvent.removeMonitor($0) }
        clickMonitors = []
    }

    func popoverDidClose(_ notification: Notification) {
        stopOutsideClickMonitors()
        monitor.wantsProcesses = false
        monitor.detailModule = nil
        popoverModule = nil
    }

    func closePopover() { popover.performClose(nil) }

    /// Developer check: the open popup as a picture, drawn from its layer tree (charts are layers).
    func popoverPicture(to path: String) {
        guard let view = popover.contentViewController?.view, let layer = view.layer else { return }
        let scale = view.window?.backingScaleFactor ?? 2
        let size = CGSize(width: view.bounds.width * scale, height: view.bounds.height * scale)
        guard let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.setFillColor(CGColor(red: 0.22, green: 0.22, blue: 0.24, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: size))
        ctx.scaleBy(x: scale, y: scale)
        layer.presentation()?.render(in: ctx) ?? layer.render(in: ctx)
        guard let cg = ctx.makeImage() else { return }
        let rep = NSBitmapImageRep(cgImage: cg)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    /// Developer check: where each status item sits on screen.
    func report() -> String {
        let pop = popover.isShown ? "popover: \(popoverModule?.rawValue ?? "?") shown" : "popover: closed"
        if let w = combinedItem?.button?.window {
            return "combined: x=\(Int(w.frame.minX)) y=\(Int(w.frame.minY)) w=\(Int(w.frame.width)) modules=\(combinedModules.map(\.rawValue))\n" + pop
        }
        return MonitorModule.allCases.compactMap { m in
            guard let item = items[m], let w = item.button?.window else { return nil }
            return "\(m.rawValue): x=\(Int(w.frame.minX)) y=\(Int(w.frame.minY)) w=\(Int(w.frame.width)) visible=\(w.isVisible) on=\(w.occlusionState.contains(.visible))"
        }.joined(separator: "\n")
    }
}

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
            item.button?.image = composite
            item.length = composite.size.width + 8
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
            item.button?.image = img
            item.length = img.size.width + 6
        }
    }

    /// Opens the popup of the widget under the pointer.
    @objc private func clickedCombined(_ sender: NSStatusBarButton) {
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

    /// Developer check: where each status item sits on screen.
    func report() -> String {
        if let w = combinedItem?.button?.window {
            return "combined: x=\(Int(w.frame.minX)) y=\(Int(w.frame.minY)) w=\(Int(w.frame.width)) modules=\(combinedModules.map(\.rawValue))"
        }
        return MonitorModule.allCases.compactMap { m in
            guard let item = items[m], let w = item.button?.window else { return nil }
            return "\(m.rawValue): x=\(Int(w.frame.minX)) y=\(Int(w.frame.minY)) w=\(Int(w.frame.width)) visible=\(w.isVisible) on=\(w.occlusionState.contains(.visible))"
        }.joined(separator: "\n")
    }
}

/// Draws the small menu-bar pictures. Drawing happens at display time, so text follows
/// the menu bar's light or dark look.
@MainActor
enum WidgetRenderer {
    static var height: CGFloat { max(18, NSStatusBar.system.thickness - 2) }

    static func value(_ m: MonitorModule, monitor: SystemMonitor, settings: MonitorSettings) -> String {
        switch m {
        case .cpu: return "\(Int(monitor.cpu.total.rounded()))%"
        case .gpu: return monitor.gpu.utilization.map { "\(Int($0))%" } ?? "—"
        case .ram: return "\(Int(monitor.memory.usedPercent.rounded()))%"
        case .disk: return "\(Int(monitor.disk.usedPercent.rounded()))%"
        case .sensors: return monitor.cpuTemp.map { "\(Int($0.rounded()))°" } ?? "—"
        case .network: return Speed.text(monitor.netRx)
        case .battery: return "\(monitor.battery.percent)%"
        case .bluetooth: return monitor.bluetooth.first?.battery.map { "\($0)%" } ?? ""
        case .clock:
            let f = DateFormatter()
            f.locale = Locale(identifier: "ru_RU")
            f.dateFormat = (settings.clockDate ? "EE d MMM  " : "") + (settings.clockSeconds ? "HH:mm:ss" : "HH:mm")
            return f.string(from: monitor.now)
        }
    }

    static func fraction(_ m: MonitorModule, monitor: SystemMonitor) -> Double {
        switch m {
        case .cpu: return monitor.cpu.total / 100
        case .gpu: return (monitor.gpu.utilization ?? 0) / 100
        case .ram: return monitor.memory.usedPercent / 100
        case .disk: return monitor.disk.usedPercent / 100
        case .sensors: return (monitor.cpuTemp ?? 0) / 100
        case .battery: return Double(monitor.battery.percent) / 100
        default: return 0
        }
    }

    static func historyKey(_ m: MonitorModule) -> String {
        switch m {
        case .sensors: return "temp"
        case .disk: return "diskWrite"
        default: return m.rawValue
        }
    }

    /// The widest value a widget can show: its width never changes, so neighbours and the popup stay put.
    static func template(_ m: MonitorModule) -> String { m == .sensors ? "100°" : "100%" }
    static let speedTemplates = ["↑ 99,9 МБ/с", "↑ 999 КБ/с", "↑ 9,99 ГБ/с", "↑ 999 Б/с"]

    static func image(_ m: MonitorModule, style: WidgetStyle, monitor: SystemMonitor, settings: MonitorSettings) -> NSImage {
        let h = height
        let valueText = value(m, monitor: monitor, settings: settings)
        let vs = CGFloat(settings.valueSize(m))
        let font = NSFont.monospacedDigitSystemFont(ofSize: vs + 1, weight: .medium)
        let small = NSFont.monospacedDigitSystemFont(ofSize: vs, weight: .semibold)
        let tiny = NSFont.systemFont(ofSize: CGFloat(settings.labelSize), weight: .bold)
        let speedFont = NSFont.monospacedDigitSystemFont(ofSize: max(7, vs - 2), weight: .semibold)
        extra = CGFloat(settings.widthAdd(m))
        let own = settings.moduleColorHex[m] ?? ""
        let vColor = own.isEmpty ? textColor(settings.valueColor, hex: settings.valueHex, m, monitor: monitor, fallback: .labelColor)
            : (NSColor(hexString: own) ?? .labelColor)
        let lColor = settings.labelColor == .load ? vColor
            : textColor(settings.labelColor, hex: settings.labelHex, m, monitor: monitor, fallback: .secondaryLabelColor)

        if m == .network {
            let up = "↑ " + Speed.text(monitor.netTx), down = "↓ " + Speed.text(monitor.netRx)
            let small = speedFont
            let tw = speedTemplates.map { width($0, small) }.max() ?? 52
            let chartW: CGFloat = style == .chart ? 30 : 0
            let rx = monitor.values("netRx"), tx = monitor.values("netTx")
            return draw(width: chartW + (chartW > 0 ? 4 : 0) + tw, height: h) { rect in
                if chartW > 0 {
                    let peak = max((rx + tx).max() ?? 1, 1)
                    chart(NSRect(x: 0, y: 2, width: chartW, height: h - 4), rx, max: peak, color: m.tint)
                    chart(NSRect(x: 0, y: 2, width: chartW, height: h - 4), tx, max: peak, color: NSColor.systemPink, frame: false)
                }
                text(up, small, at: NSPoint(x: chartW + (chartW > 0 ? 4 : 0), y: h / 2), color: vColor)
                text(down, small, at: NSPoint(x: chartW + (chartW > 0 ? 4 : 0), y: 0), color: vColor)
            }
        }
        if m == .clock {
            let w = width(valueText, font)
            return draw(width: w, height: h) { _ in text(valueText, font, at: NSPoint(x: 0, y: (h - font.capHeight) / 2 - 3), color: vColor) }
        }
        if m == .battery && style == .iconValue {
            let tw = width(template(m), font)
            let b = monitor.battery
            return draw(width: 26 + tw, height: h) { _ in
                let body = NSRect(x: 0.5, y: (h - 11) / 2, width: 20, height: 11)
                vColor.withAlphaComponent(0.55).setStroke()
                let outline = NSBezierPath(roundedRect: body, xRadius: 3, yRadius: 3)
                outline.lineWidth = 1
                outline.stroke()
                vColor.withAlphaComponent(0.55).setFill()
                NSBezierPath(roundedRect: NSRect(x: 21.5, y: h / 2 - 2, width: 1.6, height: 4), xRadius: 0.8, yRadius: 0.8).fill()
                let fillColor: NSColor = b.percent <= 20 && !b.onAC ? .systemRed : (b.charging ? .systemGreen : vColor)
                fillColor.setFill()
                NSBezierPath(roundedRect: NSRect(x: 2, y: body.minY + 1.5, width: max(1, 17 * CGFloat(b.percent) / 100), height: 8),
                             xRadius: 1.5, yRadius: 1.5).fill()
                if b.charging { symbol("bolt.fill", size: 8, in: NSRect(x: 6, y: body.minY + 1, width: 9, height: 9), color: .black) }
                text(valueText, font, rightAt: 26 + tw, y: (h - font.capHeight) / 2 - 3, color: vColor)
            }
        }

        switch style {
        case .labelValue:
            let w = max(width(m.short, tiny), width(template(m), small)) + 2
            // Caption above the number, the pair centred vertically; spacing is adjustable.
            let vCap = small.capHeight, lCap = tiny.capHeight
            let space = 2.5 + CGFloat(settings.lineSpacing)
            let vBase = max(0, (h - (vCap + space + lCap)) / 2)
            let lBase = vBase + vCap + space
            return draw(width: w, height: h) { _ in
                text(m.short, tiny, at: NSPoint(x: (w - width(m.short, tiny)) / 2, y: lBase + tiny.descender), color: lColor)
                text(valueText, small, rightAt: w - 1, y: vBase + small.descender, color: vColor)
            }
        case .chart:
            let tw = width(template(m), font)
            let key = historyKey(m)
            let maxV: Double = m == .disk ? max(monitor.values(key).max() ?? 1, 1) : 100
            return draw(width: 32 + 4 + tw, height: h) { _ in
                chart(NSRect(x: 0, y: 2, width: 32, height: h - 4), monitor.values(m == .disk ? "diskWrite" : key), max: maxV, color: m.tint)
                text(valueText, font, rightAt: 36 + tw, y: (h - font.capHeight) / 2 - 3, color: vColor)
            }
        case .bars:
            if m == .cpu {
                let cores = monitor.cpu.cores
                let w = CGFloat(max(cores.count, 1)) * 4
                return draw(width: w, height: h) { _ in
                    for (i, v) in cores.enumerated() {
                        let r = NSRect(x: CGFloat(i) * 4, y: 2, width: 3, height: h - 4)
                        vColor.withAlphaComponent(0.15).setFill(); NSBezierPath(rect: r).fill()
                        level(v / 100).setFill()
                        NSBezierPath(rect: NSRect(x: r.minX, y: r.minY, width: 3, height: max(1, r.height * v / 100))).fill()
                    }
                }
            }
            let tw = width(template(m), font)
            let f = fraction(m, monitor: monitor)
            return draw(width: 8 + tw, height: h) { _ in
                let r = NSRect(x: 0, y: 2, width: 5, height: h - 4)
                vColor.withAlphaComponent(0.18).setFill()
                NSBezierPath(roundedRect: r, xRadius: 1.5, yRadius: 1.5).fill()
                m.tint.setFill()
                NSBezierPath(roundedRect: NSRect(x: 0, y: 2, width: 5, height: max(1, r.height * f)), xRadius: 1.5, yRadius: 1.5).fill()
                text(valueText, font, rightAt: 8 + tw, y: (h - font.capHeight) / 2 - 3, color: vColor)
            }
        default:
            let hasValue = m != .bluetooth || !valueText.isEmpty
            let tw = hasValue ? width(template(m), font) + 3 : 0
            return draw(width: 16 + tw, height: h) { _ in
                symbol(m.symbol, size: 13, in: NSRect(x: 0, y: (h - 16) / 2, width: 16, height: 16), color: vColor)
                if hasValue { text(valueText, font, rightAt: 16 + tw, y: (h - font.capHeight) / 2 - 3) }
            }
        }
    }

    // MARK: Drawing helpers

    /// Extra width for the widget being drawn (global + per-module setting); content stays centred.
    private static var extra: CGFloat = 0

    private static func draw(width: CGFloat, height: CGFloat, _ body: @escaping (NSRect) -> Void) -> NSImage {
        let add = max(extra, -width * 0.4)
        let img = NSImage(size: NSSize(width: ceil(width + add), height: height), flipped: false) { rect in
            NSGraphicsContext.current?.cgContext.translateBy(x: add / 2, y: 0)
            body(rect)
            return true
        }
        img.isTemplate = false
        return img
    }

    static func width(_ s: String, _ font: NSFont) -> CGFloat { ceil((s as NSString).size(withAttributes: [.font: font]).width) }

    private static func text(_ s: String, _ font: NSFont, at p: NSPoint, color: NSColor) {
        (s as NSString).draw(at: p, withAttributes: [.font: font, .foregroundColor: color])
    }

    /// Right-aligned: the "%" stays in place when 9% becomes 10%.
    private static func text(_ s: String, _ font: NSFont, rightAt x: CGFloat, y: CGFloat, color: NSColor = .labelColor) {
        text(s, font, at: NSPoint(x: x - width(s, font), y: y), color: color)
    }

    /// Colour for numbers/captions from the settings; "по нагрузке" goes green → yellow → red.
    static func textColor(_ mode: TextColorMode, hex: String, _ m: MonitorModule, monitor: SystemMonitor, fallback: NSColor) -> NSColor {
        switch mode {
        case .auto: return fallback
        case .white: return .white
        case .black: return .black
        case .module: return m.tint
        case .custom: return NSColor(hexString: hex) ?? fallback
        case .load:
            var f = fraction(m, monitor: monitor)
            if m == .battery { f = 1 - f }               // a low battery is the bad case
            if m == .network || m == .clock || m == .bluetooth { return fallback }
            return f > 0.85 ? NSColor(srgbRed: 1, green: 0.33, blue: 0.3, alpha: 1)
                : (f > 0.6 ? NSColor(srgbRed: 1, green: 0.78, blue: 0.2, alpha: 1) : NSColor(srgbRed: 0.35, green: 0.9, blue: 0.45, alpha: 1))
        }
    }

    private static func symbol(_ name: String, size: CGFloat, in rect: NSRect, color: NSColor) {
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .medium)) else { return }
        let s = base.size
        let r = NSRect(x: rect.midX - s.width / 2, y: rect.midY - s.height / 2, width: s.width, height: s.height)
        let tinted = NSImage(size: s, flipped: false) { b in
            base.draw(in: b)
            color.set()
            b.fill(using: .sourceAtop)
            return true
        }
        tinted.draw(in: r)
    }

    private static func chart(_ r: NSRect, _ values: [Double], max: Double, color: NSColor, frame: Bool = true) {
        if frame {
            NSColor.labelColor.withAlphaComponent(0.12).setFill()
            NSBezierPath(roundedRect: r, xRadius: 2.5, yRadius: 2.5).fill()
        }
        let pts = values.suffix(30)
        guard pts.count > 1 else { return }
        let step = r.width / CGFloat(29)
        let x0 = r.maxX - step * CGFloat(pts.count - 1)
        let path = NSBezierPath()
        for (i, v) in pts.enumerated() {
            let p = NSPoint(x: x0 + step * CGFloat(i), y: r.minY + 1 + (r.height - 2) * CGFloat(min(v / max, 1)))
            i == 0 ? path.move(to: p) : path.line(to: p)
        }
        let area = path.copy() as! NSBezierPath
        area.line(to: NSPoint(x: r.maxX, y: r.minY)); area.line(to: NSPoint(x: x0, y: r.minY)); area.close()
        color.withAlphaComponent(0.35).setFill(); area.fill()
        color.setStroke(); path.lineWidth = 1.2; path.stroke()
    }

    private static func level(_ f: Double) -> NSColor {
        f > 0.8 ? .systemRed : (f > 0.5 ? .systemOrange : .systemGreen)
    }
}

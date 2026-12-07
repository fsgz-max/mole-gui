import AppKit
import SwiftUI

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

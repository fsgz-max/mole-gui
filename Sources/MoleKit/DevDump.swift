import AppKit
import SwiftUI

/// Developer check: `MoleGUI --dump-menubar DIR` saves pictures of the menu-bar widgets
/// (dark and light menu bar, every style) and of every popover, then quits.
@MainActor
enum DevDump {
    static func run(to dir: String, monitor: SystemMonitor, settings: MonitorSettings) {
        Task {
            settings.persist = false
            settings.smoothCharts = false   // the glide is a Core Animation layer: a dump draws the still chart
            monitor.wantsProcesses = true
            monitor.fullSampling = true
            for i in 0..<18 {
                monitor.detailModule = i < 6 ? .gpu : (i < 12 ? .disk : .network)
                monitor.sample()
                try? await Task.sleep(nanoseconds: 700_000_000)
            }
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            let enabled = settings.shownModules
            for (name, look) in [("dark", NSAppearance.Name.darkAqua), ("light", .aqua)] {
                let imgs = enabled.map { WidgetRenderer.image($0, style: settings.styleOf($0), monitor: monitor, settings: settings) }
                save(strip(imgs, look: look), "\(dir)/menubar_\(name).png")
            }
            var rows: [NSImage] = []
            for m in MonitorModule.allCases {
                rows.append(strip(m.styles.map { WidgetRenderer.image(m, style: $0, monitor: monitor, settings: settings) }, look: .darkAqua))
            }
            save(column(rows), "\(dir)/widgets_all_styles.png")
            // Colour options, rendered without saving anything.
            settings.persist = false
            var looks: [NSImage] = []
            let shown = settings.shownModules
            for (v, l, bd) in [(TextColorMode.auto, TextColorMode.auto, false), (.white, .white, true), (.module, .white, false),
                               (.load, .auto, false), (.custom, .custom, true)] {
                settings.valueColor = v; settings.labelColor = l; settings.backdrop = bd
                settings.valueHex = "#FFD60A"; settings.labelHex = "#9AD1FF"
                for look in [NSAppearance.Name.darkAqua, .aqua] {
                    looks.append(strip(shown.map { WidgetRenderer.image($0, style: settings.styleOf($0), monitor: monitor, settings: settings) }, look: look))
                }
            }
            save(column(looks), "\(dir)/widgets_colors.png")
            for m in MonitorModule.allCases {
                let view = ModulePopover(module: m, monitor: monitor, settings: settings)
                if let img = render(view) { save(img, "\(dir)/popover_\(m.rawValue).png") }
            }
            // Motion check: the same chart a moment apart must have moved; widget widths must not change.
            for i in 1...3 {
                if let img = render(ModulePopover(module: .cpu, monitor: monitor, settings: settings)) { save(img, "\(dir)/flow_cpu_\(i).png") }
                let widths = MonitorModule.allCases.map { "\($0.rawValue)=\(Int(WidgetRenderer.image($0, style: settings.styleOf($0), monitor: monitor, settings: settings).size.width))" }
                print("widths", i, widths.joined(separator: " "))
                monitor.sample()
                try? await Task.sleep(nanoseconds: 450_000_000)
            }
            fflush(stdout)
            AppDelegate.shared?.quitForReal()
        }
    }

    private static func strip(_ images: [NSImage], look: NSAppearance.Name) -> NSImage {
        let h = WidgetRenderer.height + 8
        let w = images.reduce(16) { $0 + $1.size.width + 14 }
        let out = NSImage(size: NSSize(width: w, height: h))
        out.lockFocus()
        NSAppearance(named: look)?.performAsCurrentDrawingAppearance {
            (look == .darkAqua ? NSColor(white: 0.12, alpha: 1) : NSColor(white: 0.93, alpha: 1)).setFill()
            NSRect(x: 0, y: 0, width: w, height: h).fill()
            var x: CGFloat = 8
            for img in images {
                img.draw(in: NSRect(x: x, y: 4, width: img.size.width, height: img.size.height))
                x += img.size.width + 14
            }
        }
        out.unlockFocus()
        return out
    }

    private static func column(_ images: [NSImage]) -> NSImage {
        let w = images.map(\.size.width).max() ?? 1
        let h = images.reduce(0) { $0 + $1.size.height }
        let out = NSImage(size: NSSize(width: w, height: h))
        out.lockFocus()
        NSColor(white: 0.12, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: w, height: h).fill()
        var y = h
        for img in images { y -= img.size.height; img.draw(at: NSPoint(x: 0, y: y), from: .zero, operation: .sourceOver, fraction: 1) }
        out.unlockFocus()
        return out
    }

    private static func render<V: View>(_ view: V) -> NSImage? {
        // The real popover draws the system's dark popover material behind the view.
        let host = NSHostingView(rootView: view.background(Color(red: 0.22, green: 0.22, blue: 0.24)).environment(\.colorScheme, .dark))
        host.appearance = NSAppearance(named: .darkAqua)
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: size.width, height: size.height),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        window.orderFrontRegardless()
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: rep)
        window.orderOut(nil)
        let img = NSImage(size: size)
        img.addRepresentation(rep)
        return img
    }

    private static func save(_ img: NSImage, _ path: String) {
        guard let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: URL(fileURLWithPath: path))
    }
}

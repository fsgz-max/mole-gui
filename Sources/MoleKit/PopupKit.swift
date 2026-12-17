import SwiftUI
import AppKit

/// Building blocks for the menu-bar popups, laid out like Stats' popups.
enum PopupColor {
    static let blue = Color(hex: 0x0A84FF)
    static let red = Color(hex: 0xFF453A)
    static let orange = Color(hex: 0xFF9F0A)
    static let pink = Color(hex: 0xFF375F)
    static let gray = Color(white: 0.45)
    static let track = Color(white: 0.42)
    static let cyan = Color(hex: 0x1BBFC4)
    static let purple = Color(hex: 0x6C63F0)
    static let green = Color(hex: 0x32D74B)
    static let secondary = Color.white.opacity(0.55)
}

struct PopupHeader: View {
    let title: String
    var body: some View {
        HStack {
            Button { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Activity Monitor.app")) } label: {
                Image(systemName: "chart.bar.xaxis").font(.system(size: 15))
            }
            .help("Открыть Мониторинг системы")
            .accessibilityLabel(Text("Открыть Мониторинг системы"))
            Spacer()
            Text(loc: title).font(.system(size: 17, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
            Spacer()
            Button { AppBridge.showSettings(.menubar) } label: {
                Image(systemName: "gearshape").font(.system(size: 15, weight: .medium))
            }
            .help("Настройки строки меню")
            .accessibilityLabel(Text("Настройки строки меню"))
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white.opacity(0.55))
        .padding(.top, 4)
    }
}

/// Ring with coloured segments clockwise from the top and the main value in the middle.
struct RingGauge: View {
    let segments: [(Double, Color)]   // fractions 0…1
    let center: String
    var size: CGFloat = 104
    var lineWidth: CGFloat = 11

    var body: some View {
        ZStack {
            Circle().stroke(PopupColor.track, lineWidth: lineWidth)
            ForEach(Array(starts.enumerated()), id: \.offset) { i, start in
                Circle()
                    .trim(from: start, to: min(1, start + max(segments[i].0, 0)))
                    .stroke(segments[i].1, style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
            }
            Text(center).font(.system(size: 19, weight: .medium)).monospacedDigit()
        }
        // No animation here: an animated trim redraws the ring at the display's frame rate for 0.4 s after
        // every sample — measured at ~10 % CPU with a popup open, against ~0 % for a plain update.
        .frame(width: size, height: size)
        .padding(lineWidth / 2)
    }

    private var starts: [Double] {
        var acc = 0.0
        return segments.map { s in defer { acc += max(s.0, 0) }; return acc }
    }
}

struct InfoLine: View {
    let symbol: String
    let value: String
    let caption: String
    var body: some View {
        HStack(alignment: .center, spacing: 9) {
            Image(systemName: symbol).font(.system(size: 15, weight: .light)).foregroundStyle(.white.opacity(0.7)).frame(width: 20)
            VStack(alignment: .leading, spacing: 0) {
                Text(value).font(.system(size: 13, weight: .semibold)).monospacedDigit().lineLimit(1).fixedSize()
                Text(caption).font(.system(size: 10)).foregroundStyle(PopupColor.secondary).lineLimit(1).fixedSize()
            }
        }
    }
}

struct Dashboard<Gauge: View, Info: View>: View {
    @ViewBuilder var gauge: Gauge
    @ViewBuilder var info: Info
    var body: some View {
        HStack(spacing: 18) {
            gauge
            VStack(alignment: .leading, spacing: 9) { info }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
    }
}

struct SectionTitle: View {
    let title: String
    init(_ title: String) { self.title = title }
    var body: some View {
        HStack(spacing: 10) {
            Rectangle().fill(Color.white.opacity(0.18)).frame(height: 1)
            Text(loc: title).font(.system(size: 12.5)).foregroundStyle(PopupColor.secondary).fixedSize()
            Rectangle().fill(Color.white.opacity(0.18)).frame(height: 1)
        }
        .padding(.vertical, 4)
    }
}

/// When the last sample arrived and how often samples come: lets a chart glide between samples.
struct ChartFlow {
    let last: Date
    let interval: Double
}

/// Filled history chart (newest on the right). With `flow` the chart glides left between samples:
/// the path is drawn once per sample (rasterized), and only its offset is animated, so it costs little CPU.
struct AreaChart: View {
    let values: [Double]
    var maxValue: Double?
    var color: Color = PopupColor.blue
    var height: CGFloat = 62
    var capacity = 150
    var flow: ChartFlow? = nil
    /// With no fixed maximum the chart scales to its highest point, as Stats does; this is the smallest top.
    var minPeak: Double = 0.0001

    var body: some View {
        GeometryReader { g in
            let step = g.size.width / CGFloat(max(capacity - 1, 1))
            if let flow, g.size.width > 0, let image = rasterized(g.size, step: step) {
                // The chart is drawn once per sample; Core Animation slides it in its own render process,
                // so the frames in between cost this app nothing.
                GlidingLayer(image: image, step: step, duration: max(flow.interval, 0.5), key: flow.last)
            } else {
                area(g.size, shift: 0)
            }
        }
        .frame(height: height)
        .clipped()
    }

    @MainActor
    private func rasterized(_ size: CGSize, step: CGFloat) -> GlideImage? {
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let r = ImageRenderer(content: area(size, shift: step).environment(\.colorScheme, .dark))
        r.scale = scale
        return r.cgImage.map { GlideImage(cg: $0, scale: scale) }
    }

    /// shift = how far right of the edge the newest point sits before the glide moves it in.
    private func area(_ size: CGSize, shift: CGFloat) -> some View {
        let vals = Array(values.suffix(capacity + 1))
        let peak = max(maxValue ?? (vals.max() ?? 1), minPeak)
        let step = size.width / CGFloat(max(capacity - 1, 1))
        let pts = vals.enumerated().map { i, v in
            CGPoint(x: size.width - step * CGFloat(vals.count - 1 - i) + shift,
                    y: size.height * (1 - CGFloat(min(max(v / peak, 0), 1))))
        }
        return Path { p in
            guard let f = pts.first, let l = pts.last else { return }
            p.move(to: CGPoint(x: f.x, y: size.height))
            pts.forEach { p.addLine(to: $0) }
            p.addLine(to: CGPoint(x: l.x, y: size.height))
            p.closeSubpath()
        }
        .fill(LinearGradient(colors: [color, color.opacity(0.55)], startPoint: .top, endPoint: .bottom))
        .frame(width: size.width + shift + step, height: size.height, alignment: .leading)
    }
}

/// A picture of the chart in a layer that Core Animation moves left by one step over the sample interval.
/// The render server interpolates the movement; the app only hands over a new picture once per sample.
struct GlideImage {
    let cg: CGImage
    let scale: CGFloat
    var size: CGSize { CGSize(width: CGFloat(cg.width) / scale, height: CGFloat(cg.height) / scale) }
}

private struct GlidingLayer: NSViewRepresentable {
    let image: GlideImage
    let step: CGFloat
    let duration: Double
    let key: Date

    func makeNSView(context: Context) -> GlideView { GlideView() }

    func updateNSView(_ view: GlideView, context: Context) {
        view.show(image, step: step, duration: duration, key: key)
    }

    final class GlideView: NSView {
        private let content = CALayer()
        private var lastKey: Date?

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer?.masksToBounds = true
            layer?.addSublayer(content)
        }

        required init?(coder: NSCoder) { fatalError("not used") }

        func show(_ image: GlideImage, step: CGFloat, duration: Double, key: Date) {
            guard key != lastKey else { return }
            lastKey = key
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            content.contents = image.cg
            content.contentsScale = image.scale
            content.contentsGravity = .resize
            content.anchorPoint = .zero
            content.frame = CGRect(origin: .zero, size: image.size)
            CATransaction.commit()
            let glide = CABasicAnimation(keyPath: "transform.translation.x")
            glide.fromValue = 0
            glide.toValue = -step
            glide.duration = duration
            glide.fillMode = .forwards
            glide.isRemovedOnCompletion = false
            content.add(glide, forKey: "glide")
        }
    }
}

/// Two-sided history: first series up (red), second down (blue), with peak labels like Stats' disk chart.
struct MirrorChart: View {
    let up: [Double]
    let down: [Double]
    var upColor: Color = PopupColor.red
    var downColor: Color = PopupColor.blue
    var label: (Double) -> String
    var height: CGFloat = 120
    var flow: ChartFlow? = nil

    var body: some View {
        let upPeak = max(up.max() ?? 0, 1), downPeak = max(down.max() ?? 0, 1)
        VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                AreaChart(values: up, maxValue: upPeak, color: upColor, height: height / 2, flow: flow)
                Text(label(up.max() ?? 0)).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.8))
            }
            Rectangle().fill(Color.white.opacity(0.15)).frame(height: 1)
            ZStack(alignment: .bottomLeading) {
                AreaChart(values: down, maxValue: downPeak, color: downColor, height: height / 2, flow: flow).scaleEffect(y: -1)
                Text(label(down.max() ?? 0)).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.8))
            }
        }
    }
}

struct DetailRow: View {
    var color: Color?
    let title: String
    let value: String
    var body: some View {
        HStack(spacing: 8) {
            if let color { RoundedRectangle(cornerRadius: 2.5).fill(color).frame(width: 11, height: 11) }
            Text(loc: title).font(.system(size: 13.5)).lineLimit(1).layoutPriority(1)
            Spacer(minLength: 6)
            Text(value).font(.system(size: 13.5, weight: .semibold)).monospacedDigit().lineLimit(1).fixedSize()
        }
    }
}

struct CoreBars: View {
    let values: [Double]
    let eCount: Int
    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(values.enumerated()), id: \.offset) { i, v in
                GeometryReader { g in
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 3).fill(Color.white.opacity(0.12))
                        RoundedRectangle(cornerRadius: 3).fill(i < eCount ? PopupColor.cyan : PopupColor.purple)
                            .frame(height: max(2, g.size.height * min(v, 100) / 100))
                    }
                }
            }
        }
        .frame(height: 46)
        // No animation: see RingGauge.
    }
}

struct ProcessTable: View {
    struct Row: Identifiable {
        let id: Int; let name: String; let value: String
        var value2: String? = nil
        /// "3 процесса" when the row adds up an app's helpers.
        var count = 1
        var bundle: String? = nil
    }
    let rows: [Row]
    var count = 8
    /// Two value columns (e.g. download and upload) instead of one.
    var columns: (String, String)? = nil

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Text("Процесс").padding(.leading, 26)
                Spacer()
                if let columns {
                    Text(columns.0).frame(width: 78, alignment: .trailing)
                    Text(columns.1).frame(width: 78, alignment: .trailing)
                } else {
                    Text("Использование")
                }
            }
            .font(.system(size: 12.5)).foregroundStyle(PopupColor.secondary)
            ForEach(0..<count, id: \.self) { i in
                if i < rows.count {
                    let r = rows[i]
                    HStack(spacing: 8) {
                        Image(nsImage: r.bundle.map(AppIcons.icon(bundle:)) ?? AppIcons.icon(pid: r.id))
                            .resizable().frame(width: 16, height: 16)
                        Text(r.name).font(.system(size: 13.5)).lineLimit(1)
                        if r.count > 1 {
                            Text(verbatim: "· \(r.count)").font(.system(size: 12)).foregroundStyle(PopupColor.secondary)
                                .help(Text(Fmt.plural(r.count, "процесс", "процесса", "процессов")))
                        }
                        Spacer()
                        Group {
                            if let v2 = r.value2 {
                                Text(r.value).frame(width: 78, alignment: .trailing)
                                Text(v2).frame(width: 78, alignment: .trailing)
                            } else {
                                Text(r.value)
                            }
                        }
                        .font(.system(size: 13.5, weight: .semibold)).monospacedDigit()
                    }
                } else {
                    // Keeps the popup the same height while the list is short; nothing is drawn.
                    Text(verbatim: " ").font(.system(size: 13.5)).frame(maxWidth: .infinity).accessibilityHidden(true)
                }
            }
        }
    }
}

@MainActor
enum AppIcons {
    private static var cache: [Int: NSImage] = [:]
    static let terminal: NSImage = {
        let path = "/System/Applications/Utilities/Terminal.app"
        return NSWorkspace.shared.icon(forFile: path)
    }()

    private static var bundleCache: [String: NSImage] = [:]
    static func icon(bundle: String) -> NSImage {
        if let hit = bundleCache[bundle] { return hit }
        let img = NSWorkspace.shared.icon(forFile: bundle)
        bundleCache[bundle] = img
        return img
    }

    /// The app's icon, or a small terminal for background processes (as Stats shows them).
    static func icon(pid: Int) -> NSImage {
        if let hit = cache[pid] { return hit }
        let img = NSRunningApplication(processIdentifier: pid_t(pid))?.icon ?? terminal
        cache[pid] = img
        return img
    }
}

enum Num {
    static func percent(_ v: Double) -> String { Fmt.number(v, digits: v < 10 && v > 0 ? 1 : 0) + "\u{202F}%" }
    static func mhz(_ v: Double?) -> String { v.map { "\(Int($0.rounded())) МГц" } ?? "—" }
    static func watts(_ v: Double?) -> String { v.map { Fmt.number($0, digits: $0 < 10 ? 2 : 1) + " Вт" } ?? "—" }
    static func temp(_ v: Double?) -> String { v.map { "\(Int($0.rounded()))°C" } ?? "—" }
}

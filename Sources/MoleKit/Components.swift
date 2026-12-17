import SwiftUI
import AppKit

enum Screen: String, CaseIterable, Identifiable {
    case overview, clean, optimize, analyze, uninstall, status, security, whitelist, settings
    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Обзор"
        case .clean: return "Очистка"
        case .optimize: return "Оптимизация"
        case .analyze: return "Анализ места"
        case .uninstall: return "Удаление программ"
        case .status: return "Состояние системы"
        case .security: return "Безопасность"
        case .whitelist: return "Белый список"
        case .settings: return "Настройки"
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.67percent"
        case .clean: return "sparkles"
        case .optimize: return "speedometer"
        case .analyze: return "chart.pie.fill"
        case .uninstall: return "xmark.app.fill"
        case .status: return "waveform.path.ecg"
        case .security: return "lock.shield.fill"
        case .whitelist: return "checklist"
        case .settings: return "gearshape.fill"
        }
    }

    /// Section colour: bright on the dark look, deeper on the light one so text in it stays readable.
    var tint: Color {
        switch self {
        case .overview: return Color(dark: 0x8B7CF6, light: 0x5B49C9)
        case .clean: return Color(dark: 0x34D399, light: 0x0B7A55)
        case .optimize: return Color(dark: 0xF5C04A, light: 0x8F5A00)
        case .analyze: return Color(dark: 0xF59E5B, light: 0xA94F06)
        case .uninstall: return Color(dark: 0x5B9BFF, light: 0x1F5FC4)
        case .status: return Color(dark: 0xF06A8E, light: 0xB3305A)
        case .security: return Color(dark: 0xF07070, light: 0xB83232)
        case .whitelist: return Color(dark: 0x7CD992, light: 0x2B7A3F)
        case .settings: return Color(dark: 0x4CC3E0, light: 0x12738C)
        }
    }

    /// ⌘1…⌘8 open the sections in this order; Settings is ⌘, as everywhere on the Mac.
    var shortcut: KeyEquivalent {
        switch self {
        case .overview: return "1"
        case .clean: return "2"
        case .optimize: return "3"
        case .analyze: return "4"
        case .uninstall: return "5"
        case .status: return "6"
        case .security: return "7"
        case .whitelist: return "8"
        case .settings: return ","
        }
    }

    var shortcutText: String { "⌘" + String(shortcut.character) }
}

/// «Графит»: one calm background for every screen. Colour marks only the section
/// (sidebar symbol, main button, charts) and real problems (orange, red).
enum Theme {
    static let background = Color(dark: 0x141519, light: 0xF5F5F7)
    static let sidebar = Color(dark: 0x1A1B20, light: 0xECECF0)
    static let card = Color(dark: 0x1D1E24, light: 0xFFFFFF)
    static let cardBorder = Color(dark: 0x2A2B33, light: 0xE3E3E8)
    /// Selected row, track of a bar or ring.
    static let raised = Color(dark: 0x2A2B33, light: 0xEBEBF0)
    static let hover = Color(dark: 0x25262D, light: 0xF1F1F4)
    static let line = Color(dark: 0x26272E, light: 0xE8E8ED)
    static let controlBorder = Color(dark: 0x33343D, light: 0xD2D2D7)
    static let text = Color(dark: 0xECECEF, light: 0x1D1D1F)
    /// Big numbers and the open section's title.
    static let strong = Color(dark: 0xFFFFFF, light: 0x000000)
    /// Labels and explanations: 7:1 on cards.
    static let secondary = Color(dark: 0xA1A1AA, light: 0x55555C)
    /// Dates, hints, units: still 4.9:1 on cards.
    static let tertiary = Color(dark: 0x8E8E99, light: 0x6B6B72)
    static let ok = Color(dark: 0x34D399, light: 0x0B7A55)
    static let warning = Color(dark: 0xF5A524, light: 0x9A5B00)
    static let danger = Color(dark: 0xF07070, light: 0xB83232)
    /// Text on a filled section-colour button.
    static let onTint = Color(dark: 0x111114, light: 0xFFFFFF)
    static let radius: CGFloat = 14
    static let gap: CGFloat = 16
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: alpha)
    }

    /// One colour for the dark look and another for the light one; follows the window's appearance.
    init(dark: UInt32, light: UInt32) {
        func ns(_ hex: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                    blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
        }
        let d = ns(dark), l = ns(light)
        self.init(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? d : l })
    }
}

extension NSColor {
    convenience init?(hexString: String) {
        var h = hexString.trimmingCharacters(in: .whitespaces)
        if h.hasPrefix("#") { h.removeFirst() }
        guard h.count == 6, let v = UInt32(h, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }

    var hexString: String {
        guard let c = usingColorSpace(.sRGB) else { return "#FFFFFF" }
        return String(format: "#%02X%02X%02X", Int(round(c.redComponent * 255)), Int(round(c.greenComponent * 255)), Int(round(c.blueComponent * 255)))
    }
}

struct ScreenBackground: View {
    let screen: Screen
    var body: some View {
        Theme.background.ignoresSafeArea()
    }
}

struct Card<Content: View>: View {
    var padding: CGFloat = 18
    var stretch = false
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: stretch ? .infinity : nil, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous).strokeBorder(Theme.cardBorder))
    }
}

/// Screen title with one short line under it and, on the right, the screen's main action.
struct ScreenHeader<Trailing: View>: View {
    let screen: Screen
    let subtitle: Text
    let trailing: Trailing

    init(screen: Screen, subtitle: String, @ViewBuilder trailing: () -> Trailing) {
        self.screen = screen
        self.subtitle = Text(loc: subtitle)
        self.trailing = trailing()
    }

    init(screen: Screen, subtitleText: Text, @ViewBuilder trailing: () -> Trailing) {
        self.screen = screen
        self.subtitle = subtitleText
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            // The subtitle never grows taller than two lines: a squeezed header once pushed
            // the whole window up (see scripts/ui_check.sh).
            VStack(alignment: .leading, spacing: 2) {
                Text(loc: screen.title).font(.system(size: 26, weight: .bold)).foregroundStyle(Theme.text).lineLimit(1)
                subtitle.font(.system(size: 13)).foregroundStyle(Theme.secondary).lineLimit(2)
            }
            .frame(minWidth: 220, alignment: .leading)
            Spacer(minLength: 12)
            trailing
        }
    }
}

extension ScreenHeader where Trailing == EmptyView {
    init(screen: Screen, subtitle: String) {
        self.init(screen: screen, subtitle: subtitle) { EmptyView() }
    }
}

struct AppIconTile: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 22
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(Theme.raised)
            .frame(width: size, height: size)
            .overlay(Image(systemName: symbol).font(.system(size: size * 0.48, weight: .semibold)).foregroundStyle(tint))
    }
}

/// The screen's main action when there is nothing else to show yet (was a big round ball).
struct BigRoundButton: View {
    let title: String
    let tint: Color
    var disabled = false
    let action: () -> Void
    var body: some View {
        Button(action: action) { Text(loc: title) }
            .buttonStyle(PillButtonStyle(tint: tint, prominent: true, large: true))
            .disabled(disabled)
    }
}

/// Buttons: «prominent» is the one main action of a screen (section colour, dark text for contrast),
/// the rest are outlined. Disabled buttons fade.
struct PillButtonStyle: ButtonStyle {
    var tint: Color = .white
    var prominent = false
    var large = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: large ? 10 : 8, style: .continuous)
        return configuration.label
            .font(.system(size: large ? 15 : 13, weight: prominent ? .semibold : .medium))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, large ? 22 : 13)
            .frame(minHeight: large ? 44 : 30)
            .background(shape.fill(prominent ? tint : (configuration.isPressed ? Theme.raised : Color.clear)))
            .overlay(shape.strokeBorder(prominent ? Color.clear : Theme.controlBorder))
            .foregroundStyle(prominent ? Theme.onTint : Theme.text)
            .contentShape(shape)
            .opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.4)
    }
}

struct Ring: View {
    let fraction: Double
    let tint: Color
    var lineWidth: CGFloat = 14
    var body: some View {
        ZStack {
            Circle().stroke(Theme.raised, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.001, min(fraction, 1)))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }
}

struct Bar: View {
    let fraction: Double
    let tint: Color
    var height: CGFloat = 6
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.raised)
                Capsule().fill(tint).frame(width: max(2, geo.size.width * min(max(fraction, 0), 1)))
            }
        }
        .frame(height: height)
    }
}

struct CheckBox: View {
    let state: CheckState
    var tint: Color = Screen.clean.tint
    var disabled = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(state == .off ? Theme.raised : tint)
                    .frame(width: 18, height: 18)
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(state == .off ? Theme.tertiary : Color.clear, lineWidth: 1.2)
                    .frame(width: 18, height: 18)
                if state != .off {
                    Image(systemName: state == .on ? "checkmark" : "minus")
                        .font(.system(size: 11, weight: .heavy)).foregroundStyle(Theme.onTint)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
    }
}

struct Spinner: View {
    var label: String
    var body: some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small).tint(Theme.secondary)
            Text(label).foregroundStyle(Theme.secondary)
        }
    }
}

func revealInFinder(_ path: String) {
    let url = URL(fileURLWithPath: path)
    if FileManager.default.fileExists(atPath: path) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    } else {
        NSWorkspace.shared.open(url.deletingLastPathComponent())
    }
}

struct StatTile: View {
    let title: String
    let value: String
    var caption: String = ""
    var symbol: String
    /// nil: a neutral grey symbol (most tiles); a colour only where the tile means a section or a state.
    var tint: Color?
    var body: some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Label(LocalizedStringKey(title), systemImage: symbol).font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.secondary).labelStyle(TileLabelStyle(tint: tint))
                Text(value).font(.system(size: 22, weight: .bold)).monospacedDigit().foregroundStyle(Theme.strong)
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text(loc: caption.isEmpty ? " " : caption).font(.system(size: 12)).foregroundStyle(Theme.tertiary)
                    .lineLimit(2, reservesSpace: true)
            }
        }
    }
}

/// Tile caption: the symbol keeps a hint of the tile's colour, the words stay grey.
struct TileLabelStyle: LabelStyle {
    let tint: Color?
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon.foregroundStyle(tint.map { AnyShapeStyle($0.opacity(0.85)) } ?? AnyShapeStyle(Theme.tertiary))
            configuration.title
        }
    }
}

/// A short note above a screen's content (a result, a hint). `tint` only for warnings.
struct Banner: View {
    let text: String
    var symbol = "info.circle"
    var tint: Color = Theme.secondary
    init(_ text: String, symbol: String = "info.circle", tint: Color = Theme.secondary) {
        self.text = text; self.symbol = symbol; self.tint = tint
    }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(loc: text).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.raised))
    }
}

/// Short answer first; the explanation opens on request ("Подробнее").
struct MoreInfo: View {
    let text: Text
    var title: LocalizedStringKey = "Подробнее"
    @UIState private var open = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { open.toggle() } label: {
                HStack(spacing: 4) {
                    Text(open ? "Скрыть" : title)
                    Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: 9, weight: .bold))
                }
            }
            .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.secondary)
            .accessibilityHint(Text("Показать объяснение"))
            if open {
                text.font(.system(size: 13)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Nothing to show yet: one symbol, one line of what to do, the action.
struct EmptyState<Action: View>: View {
    let symbol: String
    let title: String
    let text: String
    @ViewBuilder var action: Action
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 30, weight: .light)).foregroundStyle(Theme.tertiary)
            Text(loc: title).font(.system(size: 15, weight: .semibold))
            Text(loc: text).font(.system(size: 13)).foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center).frame(maxWidth: 420)
            action.padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension PillButtonStyle {
    /// Deletes or closes something: red, used only on the confirming button.
    static var danger: PillButtonStyle { PillButtonStyle(tint: Theme.danger, prominent: true) }
}

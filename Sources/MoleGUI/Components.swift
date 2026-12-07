import SwiftUI
import AppKit

enum Screen: String, CaseIterable, Identifiable {
    case overview, clean, optimize, analyze, uninstall, status, menubar, security, whitelist
    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Обзор"
        case .clean: return "Очистка"
        case .optimize: return "Оптимизация"
        case .analyze: return "Анализ места"
        case .uninstall: return "Удаление программ"
        case .status: return "Состояние системы"
        case .menubar: return "Строка меню"
        case .security: return "Безопасность"
        case .whitelist: return "Белый список"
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
        case .menubar: return "menubar.rectangle"
        case .security: return "lock.shield.fill"
        case .whitelist: return "checklist"
        }
    }

    var tint: Color {
        switch self {
        case .overview: return Color(hex: 0x8E6CF5)
        case .clean: return Color(hex: 0x2FD39A)
        case .optimize: return Color(hex: 0xFFC93C)
        case .analyze: return Color(hex: 0xFF9F45)
        case .uninstall: return Color(hex: 0x4F8CFF)
        case .status: return Color(hex: 0xFF5C8A)
        case .menubar: return Color(hex: 0x3CC8E8)
        case .security: return Color(hex: 0xFF6B6B)
        case .whitelist: return Color(hex: 0x7CE38B)
        }
    }

    var gradient: [Color] {
        switch self {
        case .overview: return [Color(hex: 0x1B1036), Color(hex: 0x3B1F72), Color(hex: 0x5B3BA8)]
        case .clean: return [Color(hex: 0x06231F), Color(hex: 0x0D4A3C), Color(hex: 0x138A68)]
        case .optimize: return [Color(hex: 0x241806), Color(hex: 0x4F3410), Color(hex: 0x8A5E14)]
        case .analyze: return [Color(hex: 0x2A0F2E), Color(hex: 0x6A2347), Color(hex: 0xB5513B)]
        case .uninstall: return [Color(hex: 0x0B1530), Color(hex: 0x14306B), Color(hex: 0x2257B5)]
        case .status: return [Color(hex: 0x220A1E), Color(hex: 0x4F1240), Color(hex: 0x8C1F5A)]
        case .menubar: return [Color(hex: 0x061A24), Color(hex: 0x0C3A4F), Color(hex: 0x15708A)]
        case .security: return [Color(hex: 0x1F0A0C), Color(hex: 0x4A1418), Color(hex: 0x86232A)]
        case .whitelist: return [Color(hex: 0x081C10), Color(hex: 0x12402A), Color(hex: 0x1E6E45)]
        }
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: alpha)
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
        ZStack {
            LinearGradient(colors: screen.gradient, startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [screen.tint.opacity(0.35), .clear], center: .topTrailing, startRadius: 10, endRadius: 520)
        }
        .ignoresSafeArea()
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
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.10)))
    }
}

struct ScreenHeader: View {
    let screen: Screen
    let subtitle: String
    var body: some View {
        HStack(spacing: 14) {
            AppIconTile(symbol: screen.symbol, tint: screen.tint, size: 46)
            VStack(alignment: .leading, spacing: 3) {
                Text(loc: screen.title).font(.system(size: 26, weight: .bold, design: .rounded))
                Text(loc: subtitle).font(.callout).foregroundStyle(.white.opacity(0.7))
            }
            Spacer()
        }
    }
}

struct AppIconTile: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 22
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
            .fill(LinearGradient(colors: [tint.opacity(0.95), tint.opacity(0.65)], startPoint: .top, endPoint: .bottom))
            .frame(width: size, height: size)
            .overlay(Image(systemName: symbol).font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(.white))
            .shadow(color: tint.opacity(0.35), radius: size * 0.12, y: 1)
    }
}

/// Big round action button in the CleanMyMac spirit.
struct BigRoundButton: View {
    let title: String
    let tint: Color
    var disabled = false
    let action: () -> Void
    @UIState private var hover = false
    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(Color.white.opacity(0.08)).frame(width: 132, height: 132)
                Circle()
                    .fill(LinearGradient(colors: [tint, tint.opacity(0.7)], startPoint: .top, endPoint: .bottom))
                    .frame(width: 110, height: 110)
                    .shadow(color: tint.opacity(hover ? 0.7 : 0.4), radius: hover ? 22 : 14)
                Text(loc: title).font(.system(size: 17, weight: .semibold, design: .rounded)).foregroundStyle(.white)
                    .multilineTextAlignment(.center).frame(width: 96)
            }
            .scaleEffect(hover && !disabled ? 1.04 : 1)
            .animation(.spring(duration: 0.25), value: hover)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1)
        .onHover { hover = $0 }
    }
}

struct PillButtonStyle: ButtonStyle {
    var tint: Color = .white
    var prominent = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background(Capsule().fill(prominent ? tint : Color.white.opacity(configuration.isPressed ? 0.22 : 0.13)))
            .foregroundStyle(prominent ? Color.black.opacity(0.85) : .white)
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

struct Ring: View {
    let fraction: Double
    let tint: Color
    var lineWidth: CGFloat = 14
    var body: some View {
        ZStack {
            Circle().stroke(Color.white.opacity(0.10), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.001, min(fraction, 1)))
                .stroke(AngularGradient(colors: [tint.opacity(0.7), tint], center: .center),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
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
                Capsule().fill(Color.white.opacity(0.10))
                Capsule().fill(tint).frame(width: max(2, geo.size.width * min(max(fraction, 0), 1)))
            }
        }
        .frame(height: height)
    }
}

struct CheckBox: View {
    let state: CheckState
    var tint: Color = Color(hex: 0x2FD39A)
    var disabled = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(state == .off ? Color.white.opacity(0.08) : tint)
                    .frame(width: 18, height: 18)
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(Color.white.opacity(state == .off ? 0.35 : 0), lineWidth: 1.2)
                    .frame(width: 18, height: 18)
                if state != .off {
                    Image(systemName: state == .on ? "checkmark" : "minus")
                        .font(.system(size: 11, weight: .heavy)).foregroundStyle(.black.opacity(0.8))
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
            ProgressView().controlSize(.small).tint(.white)
            Text(label).foregroundStyle(.white.opacity(0.8))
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
    var tint: Color
    var body: some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Label(LocalizedStringKey(title), systemImage: symbol).font(.caption.weight(.semibold)).foregroundStyle(tint)
                Text(value).font(.system(size: 22, weight: .bold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.6)
                Text(loc: caption.isEmpty ? " " : caption).font(.caption).foregroundStyle(.white.opacity(0.6))
                    .lineLimit(2, reservesSpace: true)
            }
        }
    }
}

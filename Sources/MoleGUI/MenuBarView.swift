import SwiftUI
import ServiceManagement

/// «Настройки» → «Строка меню»: which indicators, how they look, how often they update.
struct MenuBarView: View {
    @EnvironmentObject var settings: MonitorSettings
    @EnvironmentObject var monitor: SystemMonitor

    let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(settings.order) { m in ModuleCard(module: m) }
            }
            indicators
            lookCard
        }
        .onAppear {
            monitor.fullSampling = true      // every card shows live values here
            monitor.sample()
        }
        .onDisappear { monitor.fullSampling = false }
    }

    var indicators: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Text("Показатели").font(.headline)
                HStack(alignment: .top, spacing: 28) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Обновлять каждые").foregroundStyle(.white.opacity(0.75))
                            Spacer()
                            Picker("", selection: $settings.interval) {
                                ForEach([1.0, 2.0, 3.0, 5.0], id: \.self) { Text("\(Int($0)) с").tag($0) }
                            }
                            .labelsHidden().pickerStyle(.segmented).frame(width: 190)
                        }
                        HStack {
                            Text("На батарее обновлять").foregroundStyle(.white.opacity(0.75))
                            Spacer()
                            Picker("", selection: $settings.batteryInterval) {
                                Text("как от сети").tag(0.0); Text("раз в 2 с").tag(2.0); Text("раз в 3 с").tag(3.0); Text("раз в 5 с").tag(5.0)
                            }
                            .labelsHidden().frame(width: 150)
                        }
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle(isOn: $settings.combined) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Все показатели одним значком")
                                Text("Компактно, как «Combined» в Stats: помещается слева от выреза камеры.").font(.caption).foregroundStyle(.white.opacity(0.55))
                            }
                        }
                        Toggle(isOn: $settings.smoothCharts) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Плавные графики")
                                Text("Графики в окнах показателей плавно текут, как в Stats. Выключите, чтобы экономить процессор.").font(.caption).foregroundStyle(.white.opacity(0.55))
                            }
                        }
                    }
                }
            }
            .toggleStyle(.switch)
        }
    }

    /// Sizes of the menu-bar widgets: numbers, captions, spacing, width and height of the caption/number pair.
    var lookCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Вид в строке меню").font(.headline)
                    Spacer()
                    Button("Как было") { settings.resetLook() }.buttonStyle(PillButtonStyle())
                }
                MenuBarPreview()
                HStack(alignment: .top, spacing: 28) {
                    VStack(spacing: 10) {
                        LookSlider(title: "Размер цифр", value: $settings.valueSize, range: 8...15, step: 0.5, unit: "pt")
                        LookSlider(title: "Размер подписи", value: $settings.labelSize, range: 6...11, step: 0.5, unit: "pt")
                        LookSlider(title: "Высота: подпись ↔ число", value: $settings.lineSpacing, range: -3...5, step: 0.5, unit: "pt")
                    }
                    VStack(spacing: 10) {
                        LookSlider(title: "Ширина каждого раздела", value: $settings.extraWidth, range: -6...20, step: 1, unit: "pt")
                        LookSlider(title: "Промежуток между разделами", value: $settings.gap, range: 0...20, step: 1, unit: "pt")
                        ColorModeRow(title: "Цвет цифр", mode: $settings.valueColor, hex: $settings.valueHex)
                        ColorModeRow(title: "Цвет подписей", mode: $settings.labelColor, hex: $settings.labelHex)
                        HStack {
                            Toggle("Тёмная подложка", isOn: $settings.backdrop).toggleStyle(.switch).controlSize(.small)
                            Slider(value: $settings.backdropOpacity, in: 0.1...0.8).controlSize(.small).disabled(!settings.backdrop)
                            Text("\(Int(settings.backdropOpacity * 100)) %").font(.caption.monospacedDigit()).frame(width: 40)
                        }
                        Text("Ширину и размер цифр отдельного раздела меняйте на его карточке выше.")
                            .font(.caption).foregroundStyle(.white.opacity(0.55)).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }
}

struct ModuleCard: View {
    let module: MonitorModule
    @EnvironmentObject var settings: MonitorSettings
    @EnvironmentObject var monitor: SystemMonitor

    var body: some View {
        let on = settings.isOn(module)
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    AppIconTile(symbol: module.symbol, tint: module.color, size: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(module.title).font(.system(size: 14, weight: .semibold))
                        Text(liveText).font(.caption).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                    }
                    Spacer()
                    Button { settings.move(module, by: -1) } label: { Image(systemName: "chevron.left") }
                        .buttonStyle(.plain).help("Левее в строке меню")
                    Button { settings.move(module, by: 1) } label: { Image(systemName: "chevron.right") }
                        .buttonStyle(.plain).help("Правее в строке меню")
                    Toggle("", isOn: Binding(get: { on }, set: { settings.enabled[module] = $0 }))
                        .labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
                HStack(spacing: 8) {
                    // How it looks in the menu bar right now.
                    Image(nsImage: WidgetRenderer.image(module, style: settings.styleOf(module), monitor: monitor, settings: settings))
                        .padding(.horizontal, 8).frame(height: 24)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.black.opacity(0.35)))
                        .opacity(on ? 1 : 0.45)
                    Spacer()
                    if module.styles.count > 1 {
                        Picker("", selection: Binding(get: { settings.styleOf(module) }, set: { settings.style[module] = $0 })) {
                            ForEach(module.styles) { Text($0.title).tag($0) }
                        }
                        .labelsHidden().frame(width: 140)
                    }
                }
                HStack(spacing: 8) {
                    Text("Цвет").font(.caption).foregroundStyle(.white.opacity(0.75)).frame(width: 48, alignment: .leading)
                    let hex = settings.moduleColorHex[module] ?? ""
                    ColorPicker("", selection: Binding(
                        get: { Color(nsColor: NSColor(hexString: hex) ?? module.tint) },
                        set: { settings.moduleColorHex[module] = NSColor($0).hexString }), supportsOpacity: false)
                        .labelsHidden()
                    Text(hex.isEmpty ? "как у всех" : hex).font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.6))
                    Spacer()
                    if !hex.isEmpty {
                        Button("Сбросить") { settings.moduleColorHex[module] = "" }.buttonStyle(.plain).font(.caption)
                            .foregroundStyle(Color(hex: 0x5AA8FF))
                    }
                }
                LookSlider(title: "Ширина", value: Binding(get: { settings.moduleWidth[module] ?? 0 }, set: { settings.moduleWidth[module] = $0 }),
                           range: -6...24, step: 1, unit: "pt", compact: true)
                LookSlider(title: "Цифры", value: Binding(get: { settings.moduleValueSize[module] ?? 0 }, set: { settings.moduleValueSize[module] = $0 }),
                           range: 0...15, step: 0.5, unit: "pt", compact: true, zeroText: "как у всех")
            }
        }
    }

    var liveText: String {
        switch module {
        case .cpu: return "Загрузка \(Fmt.percent(monitor.cpu.total))"
        case .gpu: return "\(monitor.gpu.name), \(monitor.gpu.utilization.map { Fmt.percent($0) } ?? "—")"
        case .ram: return "\(Fmt.bytes(Int64(monitor.memory.used))) из \(Fmt.bytes(Int64(monitor.memory.total)))"
        case .disk: return "Свободно \(Fmt.bytes(monitor.disk.free))"
        case .sensors: return monitor.cpuTemp.map { "Процессор \(Fmt.number($0, digits: 0)) °C" } ?? "нет данных"
        case .network: return "↓ \(Speed.text(monitor.netRx))  ↑ \(Speed.text(monitor.netTx))"
        case .battery: return "\(monitor.battery.percent) %" + (monitor.battery.charging ? ", заряжается" : "")
        case .bluetooth: return monitor.bluetooth.isEmpty ? "нет устройств с батареей" : Fmt.plural(monitor.bluetooth.count, "устройство", "устройства", "устройств")
        case .clock: return WidgetRenderer.value(.clock, monitor: monitor, settings: settings)
        }
    }
}


/// A labelled slider for the look settings.
struct LookSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 1
    var unit = ""
    var compact = false
    var zeroText: String? = nil

    var body: some View {
        HStack(spacing: 8) {
            Text(loc: title).font(compact ? .caption : .callout).foregroundStyle(.white.opacity(0.75))
                .frame(width: compact ? 48 : 190, alignment: .leading)
            Slider(value: $value, in: range, step: step).controlSize(compact ? .mini : .small)
            Text(value == 0 && zeroText != nil ? zeroText! : (Fmt.number(value, digits: step < 1 ? 1 : 0) + " " + unit))
                .font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.7))
                .frame(width: compact ? 70 : 60, alignment: .trailing)
        }
    }
}

/// The widgets as they will sit in the menu bar, with the chosen spacing.
struct MenuBarPreview: View {
    @EnvironmentObject var settings: MonitorSettings
    @EnvironmentObject var monitor: SystemMonitor

    var body: some View {
        let mods = settings.shownModules
        HStack(spacing: settings.combined ? settings.gap : 12) {
            ForEach(mods) { m in
                Image(nsImage: WidgetRenderer.image(m, style: settings.styleOf(m), monitor: monitor, settings: settings))
            }
        }
        .padding(.horizontal, 14).frame(height: 30)
        .background(Capsule().fill(Color.black.opacity(0.45)))
        .environment(\.colorScheme, .dark)
    }
}


/// Colour mode picker plus a colour well for "Свой цвет".
struct ColorModeRow: View {
    let title: String
    @Binding var mode: TextColorMode
    @Binding var hex: String

    var body: some View {
        HStack(spacing: 8) {
            Text(loc: title).font(.callout).foregroundStyle(.white.opacity(0.75)).frame(width: 120, alignment: .leading)
            Picker("", selection: $mode) {
                ForEach(TextColorMode.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden().frame(width: 190)
            if mode == .custom {
                ColorPicker("", selection: Binding(
                    get: { Color(nsColor: NSColor(hexString: hex) ?? .white) },
                    set: { hex = NSColor($0).hexString }), supportsOpacity: false)
                    .labelsHidden()
            }
            Spacer()
        }
    }
}

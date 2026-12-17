import SwiftUI
import ServiceManagement

/// «Настройки» → «Строка меню»: a live preview on top, the sections as rows (drag to reorder,
/// click to open their fine settings), then update rate and the common look.
struct MenuBarView: View {
    @EnvironmentObject var settings: MonitorSettings
    @EnvironmentObject var monitor: SystemMonitor
    @UIState private var open: MonitorModule?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            previewCard
            Card(padding: 8) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("Разделы").font(.system(size: 15, weight: .semibold))
                        Spacer()
                        Text("перетащите строку, чтобы поменять порядок").font(.system(size: 12)).foregroundStyle(Theme.tertiary)
                    }
                    .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 8)
                    ForEach(settings.order) { m in
                        ModuleRow(module: m, open: Binding(get: { open == m }, set: { open = $0 ? m : nil }))
                            .overlay(alignment: .top) { Theme.line.frame(height: 1) }
                            .draggable(m.rawValue)
                            .dropDestination(for: String.self) { items, _ in
                                guard let raw = items.first, let dragged = MonitorModule(rawValue: raw), dragged != m,
                                      let to = settings.order.firstIndex(of: m) else { return false }
                                var o = settings.order
                                o.removeAll { $0 == dragged }
                                o.insert(dragged, at: min(to, o.count))
                                settings.order = o
                                return true
                            }
                    }
                }
            }
            indicators
            lookCard
        }
        .onAppear {
            monitor.fullSampling = true      // every row shows live values here
            if monitor.running { monitor.sample() } else { monitor.start() }
        }
        .onDisappear {
            monitor.fullSampling = false
            if !Role.isAgent { monitor.stop() }   // the window app samples only while this tab is open
        }
    }

    var previewCard: some View {
        Card(padding: 20) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Так выглядит строка меню").font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Toggle("Одним значком", isOn: $settings.combined).toggleStyle(.switch).controlSize(.small)
                        .help("Компактно, как «Combined» в Stats: помещается слева от выреза камеры.")
                }
                HStack {
                    Spacer()
                    MenuBarPreview().scaleEffect(1.25).padding(.vertical, 6)
                    Spacer()
                }
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.raised))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("Предпросмотр строки меню"))
            }
        }
    }

    var indicators: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Text("Обновление").font(.system(size: 15, weight: .semibold))
                HStack(alignment: .top, spacing: 28) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Обновлять каждые").foregroundStyle(Theme.secondary)
                            Spacer()
                            Picker("", selection: $settings.interval) {
                                ForEach([1.0, 2.0, 3.0, 5.0], id: \.self) { Text("\(Int($0)) с").tag($0) }
                            }
                            .labelsHidden().pickerStyle(.segmented).frame(width: 190)
                        }
                        HStack {
                            Text("На батарее обновлять").foregroundStyle(Theme.secondary)
                            Spacer()
                            Picker("", selection: $settings.batteryInterval) {
                                Text("как от сети").tag(0.0); Text("раз в 2 с").tag(2.0); Text("раз в 3 с").tag(3.0); Text("раз в 5 с").tag(5.0)
                            }
                            .labelsHidden().frame(width: 150)
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle("Плавные графики", isOn: $settings.smoothCharts)
                        Text("Графики в окнах показателей плавно текут. Выключите, чтобы экономить процессор. При «Уменьшить движение» в настройках macOS они не движутся.")
                            .font(.caption).foregroundStyle(Theme.tertiary).fixedSize(horizontal: false, vertical: true)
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
                    Text("Общий вид").font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Button("Как было") { settings.resetLook() }.buttonStyle(PillButtonStyle())
                }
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
                    }
                }
            }
        }
    }
}

/// One menu-bar section: what it shows now and its widget; opens to its own colour, width and digits.
struct ModuleRow: View {
    let module: MonitorModule
    @Binding var open: Bool
    @EnvironmentObject var settings: MonitorSettings
    @EnvironmentObject var monitor: SystemMonitor
    @UIState private var hover = false

    var body: some View {
        let on = settings.isOn(module)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: "line.3.horizontal").font(.system(size: 12)).foregroundStyle(Theme.tertiary)
                    .opacity(hover ? 1 : 0.5).help("Перетащите, чтобы поменять порядок")
                    .accessibilityHidden(true)
                Image(systemName: module.symbol).font(.system(size: 14)).foregroundStyle(on ? module.color : Theme.tertiary)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(module.title).font(.system(size: 13, weight: .medium))
                    Text(liveText).font(.system(size: 12)).foregroundStyle(Theme.tertiary).lineLimit(1)
                }
                Spacer(minLength: 12)
                Image(nsImage: WidgetRenderer.image(module, style: settings.styleOf(module), monitor: monitor, settings: settings))
                    .padding(.horizontal, 8).frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color(hex: 0x26262B)))
                    .opacity(on ? 1 : 0.4)
                    .accessibilityHidden(true)
                Toggle("", isOn: Binding(get: { on }, set: { settings.enabled[module] = $0 }))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
                    .accessibilityLabel(Text(module.title))
                Button { open.toggle() } label: {
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold))
                        .rotationEffect(.degrees(open ? 180 : 0)).foregroundStyle(Theme.secondary)
                        .frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(open ? "Скрыть настройки раздела" : "Настройки раздела")
                .accessibilityLabel(Text(open ? "Скрыть настройки раздела" : "Настройки раздела"))
            }
            .padding(.horizontal, 12).frame(minHeight: 54)
            .contentShape(Rectangle())
            .onTapGesture { open.toggle() }
            if open { details }
        }
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(open || hover ? Theme.hover : Color.clear))
        .onHover { hover = $0 }
    }

    var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            if module.styles.count > 1 {
                HStack {
                    Text("Вид").font(.caption).foregroundStyle(Theme.secondary).frame(width: 48, alignment: .leading)
                    Picker("", selection: Binding(get: { settings.styleOf(module) }, set: { settings.style[module] = $0 })) {
                        ForEach(module.styles) { Text($0.title).tag($0) }
                    }
                    .labelsHidden().frame(width: 180)
                    Spacer()
                }
            }
            HStack(spacing: 8) {
                Text("Цвет").font(.caption).foregroundStyle(Theme.secondary).frame(width: 48, alignment: .leading)
                let hex = settings.moduleColorHex[module] ?? ""
                ColorPicker("", selection: Binding(
                    get: { Color(nsColor: NSColor(hexString: hex) ?? module.tint) },
                    set: { settings.moduleColorHex[module] = NSColor($0).hexString }), supportsOpacity: false)
                    .labelsHidden()
                Text(hex.isEmpty ? "как у всех" : hex).font(.caption.monospacedDigit()).foregroundStyle(Theme.tertiary)
                if !hex.isEmpty {
                    Button("Сбросить") { settings.moduleColorHex[module] = "" }.buttonStyle(.plain).font(.caption)
                        .foregroundStyle(Screen.settings.tint)
                }
                Spacer()
            }
            HStack(spacing: 28) {
                LookSlider(title: "Ширина", value: Binding(get: { settings.moduleWidth[module] ?? 0 }, set: { settings.moduleWidth[module] = $0 }),
                           range: -6...24, step: 1, unit: "pt", compact: true)
                LookSlider(title: "Цифры", value: Binding(get: { settings.moduleValueSize[module] ?? 0 }, set: { settings.moduleValueSize[module] = $0 }),
                           range: 0...15, step: 0.5, unit: "pt", compact: true, zeroText: "как у всех")
            }
        }
        .padding(.leading, 56).padding(.trailing, 12).padding(.bottom, 12)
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
            Text(loc: title).font(compact ? .caption : .callout).foregroundStyle(Theme.secondary)
                .frame(width: compact ? 48 : 190, alignment: .leading)
            Slider(value: $value, in: range, step: step).controlSize(compact ? .mini : .small)
            Text(value == 0 && zeroText != nil ? zeroText! : (Fmt.number(value, digits: step < 1 ? 1 : 0) + " " + unit))
                .font(.caption.monospacedDigit()).foregroundStyle(Theme.secondary)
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
        .background(Capsule().fill(Color(hex: 0x1C1C1F)))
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
            Text(loc: title).font(.callout).foregroundStyle(Theme.secondary).frame(width: 120, alignment: .leading)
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

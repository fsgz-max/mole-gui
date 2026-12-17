import SwiftUI

/// The popup that opens from a menu-bar item, laid out like Stats.
struct ModulePopover: View {
    let module: MonitorModule
    @ObservedObject var monitor: SystemMonitor
    @ObservedObject var settings: MonitorSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PopupHeader(title: title)
            content
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(width: 310)
        .foregroundStyle(.white)
    }

    var title: String {
        switch module {
        case .gpu: return "Видеочип"
        case .ram: return "Оперативная память"
        default: return module.title
        }
    }

    @ViewBuilder var content: some View {
        switch module {
        case .cpu: cpu
        case .gpu: gpu
        case .ram: ram
        case .disk: disk
        case .sensors: sensors
        case .network: network
        case .battery: battery
        case .bluetooth: bluetooth
        case .clock: clock
        }
    }

    // MARK: CPU

    var cpu: some View {
        let c = monitor.cpu
        let e = Array(c.cores.prefix(c.eCores)), p = Array(c.cores.dropFirst(c.eCores))
        return VStack(spacing: 10) {
            Dashboard {
                RingGauge(segments: [(c.system / 100, PopupColor.red), (c.user / 100, PopupColor.blue)], center: "\(Int(c.total.rounded()))\u{202F}%")
            } info: {
                InfoLine(symbol: "thermometer.medium", value: Num.temp(monitor.cpuTemp), caption: "Температура")
                InfoLine(symbol: "waveform.path.ecg", value: monitor.perf.freqAll.map { Fmt.number($0 / 1000, digits: 1) + " ГГц" } ?? "—", caption: "Частота")
                InfoLine(symbol: "clock", value: SystemClock.uptimeText(), caption: "Время работы")
            }
            SectionTitle("История использования")
            AreaChart(values: monitor.values("cpu"), flow: monitor.flow, minPeak: 10)
            CoreBars(values: c.cores, eCount: c.eCores)
            SectionTitle("Подробности")
            VStack(spacing: 7) {
                DetailRow(color: PopupColor.red, title: "Система:", value: Num.percent(c.system))
                DetailRow(color: PopupColor.blue, title: "Пользователь:", value: Num.percent(c.user))
                DetailRow(color: PopupColor.gray, title: "Свободно:", value: Num.percent(max(0, 100 - c.total)))
                if !e.isEmpty { DetailRow(color: PopupColor.cyan, title: "Энергоэффективные ядра:", value: Num.percent(avg(e))) }
                if !p.isEmpty { DetailRow(color: PopupColor.purple, title: "Производительные ядра:", value: Num.percent(avg(p))) }
            }
            SectionTitle("Частота")
            VStack(spacing: 7) {
                DetailRow(title: "Все ядра:", value: Num.mhz(monitor.perf.freqAll))
                DetailRow(color: PopupColor.cyan, title: "Энергоэффективные ядра:", value: Num.mhz(monitor.perf.freqE))
                DetailRow(color: PopupColor.purple, title: "Производительные ядра:", value: Num.mhz(monitor.perf.freqP))
            }
            SectionTitle("Средняя нагрузка")
            HStack {
                loadColumn("1 минута", c.load.0); loadColumn("5 минут", c.load.1); loadColumn("15 минут", c.load.2)
            }
            SectionTitle("Топ процессы")
            ProcessTable(rows: monitor.topCPU.map { .init(id: $0.pid, name: $0.name, value: Fmt.number($0.cpu, digits: 1) + "\u{202F}%", count: $0.count, bundle: $0.bundle) })
        }
    }

    func avg(_ v: [Double]) -> Double { v.isEmpty ? 0 : v.reduce(0, +) / Double(v.count) }

    func loadColumn(_ title: String, _ v: Double) -> some View {
        VStack(spacing: 2) {
            Text(loc: title).font(.system(size: 12.5)).foregroundStyle(PopupColor.secondary)
            Text(Fmt.number(v, digits: 2)).font(.system(size: 19, weight: .medium)).monospacedDigit()
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: GPU

    var gpu: some View {
        let g = monitor.gpu
        return VStack(spacing: 10) {
            Dashboard {
                RingGauge(segments: [((g.utilization ?? 0) / 100, PopupColor.blue)], center: "\(Int((g.utilization ?? 0).rounded()))\u{202F}%")
            } info: {
                InfoLine(symbol: "memorychip", value: g.memoryInUse.map { Fmt.bytes(Int64($0)) } ?? "—", caption: "Память видеочипа")
                InfoLine(symbol: "bolt", value: Num.watts(monitor.perf.gpuWatts), caption: "Мощность")
                InfoLine(symbol: "cpu", value: Num.watts(monitor.perf.aneWatts), caption: "Нейроядро (ANE)")
            }
            SectionTitle("История использования")
            AreaChart(values: monitor.values("gpu"), flow: monitor.flow, minPeak: 5)
            SectionTitle("Подробности")
            VStack(spacing: 7) {
                DetailRow(title: "Модель:", value: g.name + (g.cores.map { ", \($0) ядер" } ?? ""))
                DetailRow(color: PopupColor.blue, title: "Отрисовка:", value: g.renderer.map { Num.percent($0) } ?? "—")
                DetailRow(color: PopupColor.cyan, title: "Геометрия:", value: g.tiler.map { Num.percent($0) } ?? "—")
            }
            SectionTitle("Топ процессы")
            ProcessTable(rows: monitor.gpuProcs.map { .init(id: $0.pid, name: $0.name, value: Fmt.number($0.value, digits: 1) + "\u{202F}%") },
                         count: 5)
        }
    }

    // MARK: RAM

    var ram: some View {
        let m = monitor.memory
        let t = Double(max(m.total, 1))
        return VStack(spacing: 10) {
            Dashboard {
                RingGauge(segments: [(Double(m.app) / t, PopupColor.blue), (Double(m.wired) / t, PopupColor.orange),
                                     (Double(m.compressed) / t, PopupColor.pink)],
                          center: "\(Int(m.usedPercent.rounded()))\u{202F}%")
            } info: {
                InfoLine(symbol: "memorychip", value: Fmt.bytes(Int64(m.used)), caption: "Использование")
                InfoLine(symbol: "waveform.path.ecg", value: "\(m.level)\u{202F}%", caption: "Уровень нагрузки")
                InfoLine(symbol: "clock", value: Fmt.bytes(Int64(m.swapUsed)), caption: "SWAP")
            }
            SectionTitle("История использования")
            AreaChart(values: monitor.values("ram"), maxValue: 100, flow: monitor.flow)
            SectionTitle("Подробности")
            VStack(spacing: 7) {
                DetailRow(title: "Используется:", value: Fmt.bytes(Int64(m.used)))
                GeometryReader { g in
                    HStack(spacing: 0) {
                        Rectangle().fill(PopupColor.blue).frame(width: g.size.width * Double(m.app) / t)
                        Rectangle().fill(PopupColor.orange).frame(width: g.size.width * Double(m.wired) / t)
                        Rectangle().fill(PopupColor.pink).frame(width: g.size.width * Double(m.compressed) / t)
                        Rectangle().fill(PopupColor.track)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                }
                .frame(height: 10)
                DetailRow(color: PopupColor.blue, title: "Программы:", value: Fmt.bytes(Int64(m.app)))
                DetailRow(color: PopupColor.orange, title: "Зарезервированная:", value: Fmt.bytes(Int64(m.wired)))
                DetailRow(color: PopupColor.pink, title: "Сжатая:", value: Fmt.bytes(Int64(m.compressed)))
                DetailRow(color: PopupColor.track, title: "Свободная:", value: Fmt.bytes(Int64(m.free)))
                DetailRow(title: "Давление памяти:", value: m.pressure >= 4 ? "Критическое" : (m.pressure >= 2 ? "Повышенное" : "Нормальное"))
            }
            SectionTitle("Топ процессы")
            ProcessTable(rows: monitor.topMemory.map { .init(id: $0.pid, name: $0.name, value: Fmt.bytes(Int64($0.memory)), count: $0.count, bundle: $0.bundle) })
            HStack {
                Button { AppBridge.openFree() } label: { Label("Освободить…", systemImage: "bolt.fill") }
                Spacer()
                Button { AppBridge.showMain(.optimize) } label: { Label("Почему занято?", systemImage: "questionmark.circle") }
            }
            .buttonStyle(.plain).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(PopupColor.blue)
            .padding(.top, 4)
        }
    }

    // MARK: Disk

    var disk: some View {
        let d = monitor.disk
        return VStack(spacing: 10) {
            Dashboard {
                RingGauge(segments: [(d.usedPercent / 100, PopupColor.blue)], center: "\(Int(d.usedPercent.rounded()))\u{202F}%")
            } info: {
                InfoLine(symbol: "circle", value: Fmt.bytes(d.free), caption: "Свободная")
                InfoLine(symbol: "circle.fill", value: Fmt.bytes(d.total - d.free), caption: "Используется")
                InfoLine(symbol: "arrow.up", value: Speed.text(monitor.diskWrite), caption: "Запись")
                InfoLine(symbol: "arrow.down", value: Speed.text(monitor.diskRead), caption: "Чтение")
            }
            SectionTitle("История использования")
            MirrorChart(up: monitor.values("diskWrite"), down: monitor.values("diskRead"), label: { Speed.text($0) }, flow: monitor.flow)
            SectionTitle("Топ процессы")
            ProcessTable(rows: monitor.diskProcs.map { .init(id: $0.pid, name: $0.name, value: Speed.text($0.value + $0.value2)) })
        }
    }

    // MARK: Sensors

    var sensors: some View {
        let summary = SensorReader.summary(monitor.sensors)
        return VStack(spacing: 10) {
            SectionTitle("Температура")
            VStack(spacing: 7) {
                ForEach(summary) { s in DetailRow(color: color(for: s.celsius), title: s.name + ":", value: Num.temp(s.celsius)) }
            }
            AreaChart(values: monitor.values("temp"), maxValue: 110, color: PopupColor.red, height: 50, flow: monitor.flow)
            SectionTitle("Мощность")
            VStack(spacing: 7) {
                DetailRow(title: "Процессор:", value: Num.watts(monitor.perf.cpuWatts))
                DetailRow(title: "Видеочип:", value: Num.watts(monitor.perf.gpuWatts))
                DetailRow(title: "Нейросопроцессор (ANE):", value: Num.watts(monitor.perf.aneWatts))
                DetailRow(title: "Вся система:", value: Num.watts(monitor.battery.systemWatts))
            }
            SectionTitle("Все датчики (\(monitor.sensors.count))")
            ScrollView {
                VStack(spacing: 5) {
                    ForEach(monitor.sensors) { s in DetailRow(title: s.name, value: "\(Fmt.number(s.celsius, digits: 1))°C") }
                }
            }
            .frame(height: 190)
            SectionTitle("Вентиляторы")
            Text("Нет: MacBook Air охлаждается пассивно").font(.system(size: 12.5)).foregroundStyle(PopupColor.secondary)
        }
    }

    func color(for c: Double) -> Color { c > 85 ? PopupColor.red : (c > 65 ? PopupColor.orange : PopupColor.green) }

    // MARK: Network

    var network: some View {
        VStack(spacing: 10) {
            HStack {
                bigValue("Загрузка", Speed.text(monitor.netRx), PopupColor.blue)
                bigValue("Отдача", Speed.text(monitor.netTx), PopupColor.red)
            }
            SectionTitle("История использования")
            MirrorChart(up: monitor.values("netTx"), down: monitor.values("netRx"), label: { Speed.text($0) }, flow: monitor.flow)
            SectionTitle("Топ процессы")
            ProcessTable(rows: monitor.netProcs.map { .init(id: $0.pid, name: $0.name, value: Speed.text($0.value), value2: Speed.text($0.value2)) },
                         count: 6, columns: ("Загрузка", "Отдача"))
            SectionTitle("Подробности")
            VStack(spacing: 7) {
                let today = monitor.longHistory.netDays[LongHistory.day(Date())]
                if let today {
                    DetailRow(color: PopupColor.blue, title: "Сегодня загружено:", value: Fmt.bytes(today.rx))
                    DetailRow(color: PopupColor.red, title: "Сегодня отдано:", value: Fmt.bytes(today.tx))
                }
                DetailRow(color: PopupColor.blue, title: "Всего загружено:", value: Fmt.bytes(Int64(monitor.netTotal.rx)))
                DetailRow(color: PopupColor.red, title: "Всего отдано:", value: Fmt.bytes(Int64(monitor.netTotal.tx)))
                ForEach(monitor.addresses.sorted(by: { $0.key < $1.key }), id: \.key) { name, ip in
                    DetailRow(title: (name.hasPrefix("utun") ? "VPN (\(name))" : "Интерфейс \(name)") + ":", value: ip)
                }
            }
        }
    }

    func bigValue(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 5) { Circle().fill(color).frame(width: 8, height: 8); Text(loc: title).font(.system(size: 12.5)).foregroundStyle(PopupColor.secondary) }
            Text(value).font(.system(size: 20, weight: .medium)).monospacedDigit()
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Battery

    var battery: some View {
        let b = monitor.battery
        let tint = b.percent <= 20 && !b.onAC ? PopupColor.red : PopupColor.green
        return VStack(spacing: 10) {
            Dashboard {
                RingGauge(segments: [(Double(b.percent) / 100, tint)], center: "\(b.percent)\u{202F}%")
            } info: {
                InfoLine(symbol: b.onAC ? "powerplug" : "battery.75percent", value: b.onAC ? "Адаптер" : "Батарея", caption: "Источник питания")
                InfoLine(symbol: "clock", value: b.minutesLeft.map { "\($0 / 60) ч \($0 % 60) мин" } ?? "—", caption: b.charging ? "До полной зарядки" : "Осталось")
                InfoLine(symbol: "heart", value: b.healthPercent.map { "\($0)\u{202F}%" } ?? "—", caption: "Здоровье")
            }
            SectionTitle("Подробности")
            VStack(spacing: 7) {
                DetailRow(title: "Уровень:", value: "\(b.percent)\u{202F}%")
                DetailRow(title: "Состояние:", value: b.charging ? "Заряжается" : (b.onAC ? "Не заряжается" : "Разряжается"))
                DetailRow(title: "Циклы:", value: b.cycles.map(String.init) ?? "—")
                DetailRow(title: "Температура:", value: SensorReader.summary(monitor.sensors).first { $0.name == "Батарея" }.map { "\(Fmt.number($0.celsius, digits: 1))°C" } ?? "—")
                DetailRow(title: "Мощность:", value: Num.watts(b.batteryWatts.map(abs)))
            }
            SectionTitle("Адаптер питания")
            VStack(spacing: 7) {
                DetailRow(title: "Подключён:", value: b.onAC ? "Да" : "Нет")
                DetailRow(title: "Мощность адаптера:", value: b.onAC ? (b.adapterWatts.map { "\($0) Вт" } ?? "—") : "—")
                DetailRow(title: "Mac потребляет:", value: Num.watts(b.systemWatts))
            }
        }
    }

    // MARK: Bluetooth & clock

    var bluetooth: some View {
        VStack(spacing: 10) {
            SectionTitle("Устройства")
            if monitor.bluetooth.isEmpty {
                Text("Нет подключённых устройств, которые сообщают заряд").font(.system(size: 12.5)).foregroundStyle(PopupColor.secondary)
            }
            ForEach(monitor.bluetooth) { d in
                VStack(spacing: 4) {
                    DetailRow(title: d.name, value: d.battery.map { "\($0)\u{202F}%" } ?? "—")
                    AreaChart(values: [Double(d.battery ?? 0), Double(d.battery ?? 0)], maxValue: 100, color: PopupColor.blue, height: 4, capacity: 2)
                }
            }
        }
    }

    var clock: some View {
        VStack(spacing: 10) {
            Text(WidgetRenderer.value(.clock, monitor: monitor, settings: settings)).font(.system(size: 26, weight: .medium)).monospacedDigit()
            Text(monitor.now.formatted(.dateTime.weekday(.wide).day().month(.wide).year().locale(Locale(identifier: "ru_RU"))))
                .foregroundStyle(PopupColor.secondary)
            SectionTitle("Часовые пояса")
            VStack(spacing: 7) {
                ForEach(settings.zones, id: \.self) { id in
                    if let tz = TimeZone(identifier: id) {
                        let diff = WorldZones.difference(tz.secondsFromGMT())
                        DetailRow(title: WorldZones.title(id, custom: settings.zoneNames),
                                  value: Self.time(monitor.now, tz) + (diff.isEmpty ? "" : "  " + diff))
                    }
                }
                if settings.zones.isEmpty {
                    Button("Добавить города…") { AppBridge.showSettings(.clock) }.buttonStyle(.plain)
                        .font(.system(size: 12.5)).foregroundStyle(PopupColor.blue)
                }
            }
        }
    }

    static func time(_ date: Date, _ tz: TimeZone) -> String {
        let f = DateFormatter()
        f.timeZone = tz
        f.dateFormat = "HH:mm, EE"
        f.locale = Locale(identifier: "ru_RU")
        return f.string(from: date)
    }
}

/// Lets AppKit code (menu-bar popovers) open the SwiftUI window on a given screen.
@MainActor
enum AppBridge {
    static var openWindow: (() -> Void)?
    static weak var appState: AppState?

    static func showSettings(_ tab: SettingsTab) {
        if Role.isAgent { close(); AgentControl.openApp("settings/\(tab)"); return }
        appState?.settingsTab = tab
        showMain(.settings)
    }

    static func showMain(_ screen: Screen) {
        if Role.isAgent { close(); AgentControl.openApp("screen/\(screen.rawValue)"); return }
        NSApp.setActivationPolicy(.regular)
        appState?.screen = screen
        if let w = NSApp.windows.first(where: { $0.identifier?.rawValue == "main" }), w.isVisible {
            w.makeKeyAndOrderFront(nil)
        } else {
            openWindow?()
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    /// «Освободить память» from the menu bar.
    static func openFree() {
        if Role.isAgent { close(); AgentControl.openApp("free"); return }
        showMain(.optimize)
        AppDelegate.shared?.optimize.openFree()
    }

    /// Leftovers of an app that was just dragged to the Trash.
    static func openOrphans() {
        if Role.isAgent { close(); AgentControl.openApp("orphans"); return }
        showMain(.uninstall)
        AppDelegate.shared?.uninstall.tab = .orphans
        AppDelegate.shared?.uninstall.scanOrphans()
    }

    private static func close() { AgentDelegate.shared?.menuBar?.closePopover() }

    /// In the window app: molegui://screen/clean, molegui://settings/menubar, molegui://free, molegui://orphans.
    static func handle(_ url: URL) {
        guard url.scheme == "molegui" else { return }
        let parts = ([url.host ?? ""] + url.pathComponents.filter { $0 != "/" })
        switch parts.first {
        case "screen": showMain(parts.count > 1 ? Screen(rawValue: parts[1]) ?? .overview : .overview)
        case "settings": showSettings(SettingsTab.allCases.first { parts.count > 1 && "\($0)" == parts[1] } ?? .general)
        case "free": openFree()
        case "orphans": openOrphans()
        default: showMain(appState?.screen ?? .overview)
        }
    }
}


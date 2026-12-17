import SwiftUI

/// 24-hour history (one point per minute) and battery health per day, saved between launches.
@MainActor
final class LongHistory: ObservableObject {
    struct Point: Codable, Hashable { let t: Double; let v: Double }
    struct BatteryDay: Codable, Hashable { let health: Int; let cycles: Int }
    struct NetDay: Codable, Hashable { var rx: Int64 = 0; var tx: Int64 = 0 }
    private struct Stored: Codable {
        var series: [String: [Point]]
        var battery: [String: BatteryDay]
        var disk: [String: Int64]?
        var net: [String: NetDay]?
    }

    @Published private(set) var series: [String: [Point]] = [:]
    @Published private(set) var battery: [String: BatteryDay] = [:]
    /// Free disk space, the last reading of each day.
    @Published private(set) var diskFree: [String: Int64] = [:]
    /// Bytes received and sent over Wi-Fi/Ethernet per day, while the app runs.
    @Published private(set) var netDays: [String: NetDay] = [:]
    private var lastCounters: (rx: UInt64, tx: UInt64)?
    private var lastDiskRead = Date.distantPast
    private var acc: [String: (sum: Double, n: Int)] = [:]
    private var minuteStart = Date()
    private var lastSave = Date()

    static let keys = ["cpu", "ram", "gpu", "temp", "netRx", "netTx"]
    static var file: URL { Whitelist.supportDir.appendingPathComponent("history.json") }

    init() { load() }

    /// In the window app the agent writes history.json; the app only reads it.
    var readOnly: Bool { !Role.isAgent && !LaunchOptions.has("--dump-menubar") }

    /// Read again what the agent saved (Overview and Status screens call this when they appear).
    func reload() { load() }

    func add(_ key: String, _ v: Double) {
        guard Self.keys.contains(key), v.isFinite else { return }
        let a = acc[key] ?? (0, 0)
        acc[key] = (a.sum + v, a.n + 1)
    }

    /// Called after every sample: closes a minute, records today's battery health.
    func tick(battery b: BatterySample) {
        guard !readOnly else { return }
        let now = Date()
        guard now.timeIntervalSince(minuteStart) >= 60 else { return }
        let cutoff = now.timeIntervalSince1970 - 86400
        for (k, a) in acc where a.n > 0 {
            var s = series[k] ?? []
            s.append(Point(t: now.timeIntervalSince1970, v: a.sum / Double(a.n)))
            s.removeAll { $0.t < cutoff }
            series[k] = s
        }
        acc = [:]
        minuteStart = now
        let today = Self.day(now)
        if b.present, let h = b.healthPercent {
            battery[today] = BatteryDay(health: h, cycles: b.cycles ?? 0)
            Self.trim(&battery)
        }
        if now.timeIntervalSince(lastDiskRead) >= 600 {
            lastDiskRead = now
            let d = DiskSpace.read()
            if d.total > 0 { diskFree[today] = d.free; Self.trim(&diskFree) }
        }
        let counters = NetworkReader.counters().filter { NetworkReader.isPhysical($0.key) }.values
        let rx = counters.reduce(UInt64(0)) { $0 + $1.rx }, tx = counters.reduce(UInt64(0)) { $0 + $1.tx }
        if let l = lastCounters {
            // Counters start again from zero after a reboot or when an interface comes back.
            let drx = rx >= l.rx ? rx - l.rx : rx, dtx = tx >= l.tx ? tx - l.tx : tx
            var day = netDays[today] ?? NetDay()
            day.rx += Int64(clamping: drx)
            day.tx += Int64(clamping: dtx)
            netDays[today] = day
            Self.trim(&netDays)
        }
        lastCounters = (rx, tx)
        if now.timeIntervalSince(lastSave) > 600 { save() }
    }

    private static func trim<V>(_ dict: inout [String: V], keep: Int = 400) {
        guard dict.count > keep else { return }
        for k in dict.keys.sorted().prefix(dict.count - keep) { dict.removeValue(forKey: k) }
    }

    /// Change of free space per day over the last 30 days (least squares) and, when it shrinks, days until it runs out.
    /// Needs readings from at least 5 different days.
    func diskTrend(now: Date = Date()) -> (perDay: Double, daysLeft: Int?)? {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        let pts = diskFree.compactMap { k, v -> (Double, Double)? in
            guard let d = f.date(from: k), now.timeIntervalSince(d) < 31 * 86400 else { return nil }
            return (d.timeIntervalSince1970 / 86400, Double(v))
        }
        guard pts.count >= 5 else { return nil }
        let n = Double(pts.count)
        let mx = pts.reduce(0) { $0 + $1.0 } / n, my = pts.reduce(0) { $0 + $1.1 } / n
        let sxx = pts.reduce(0) { $0 + ($1.0 - mx) * ($1.0 - mx) }
        guard sxx > 0 else { return nil }
        let slope = pts.reduce(0) { $0 + ($1.0 - mx) * ($1.1 - my) } / sxx
        let latest = pts.max { $0.0 < $1.0 }?.1 ?? 0
        let left = slope < -50_000_000 ? Int((latest / -slope).rounded()) : nil
        return (slope, left)
    }

    static func day(_ d: Date) -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f.string(from: d)
    }

    func save() {
        guard !readOnly else { return }
        lastSave = Date()
        try? FileManager.default.createDirectory(at: Whitelist.supportDir, withIntermediateDirectories: true)
        if let data = try? JSONEncoder().encode(Stored(series: series, battery: battery, disk: diskFree, net: netDays)) {
            try? data.write(to: Self.file)
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: Self.file), let s = try? JSONDecoder().decode(Stored.self, from: data) else { return }
        let cutoff = Date().timeIntervalSince1970 - 86400
        series = s.series.mapValues { $0.filter { $0.t >= cutoff } }
        battery = s.battery
        diskFree = s.disk ?? [:]
        netDays = s.net ?? [:]
    }

    /// Seeds data for tests and the developer snapshot.
    func setDiskFree(_ v: [String: Int64]) { diskFree = v }

    /// Values spread over 24 h: one slot per minute, empty minutes stay at the previous value.
    func dayValues(_ key: String) -> [Double] {
        let pts = series[key] ?? []
        guard let first = pts.first else { return [] }
        let start = max(first.t, Date().timeIntervalSince1970 - 86400)
        var out: [Double] = []
        var i = 0, last = first.v
        var t = start
        while t <= Date().timeIntervalSince1970 {
            while i < pts.count && pts[i].t <= t + 30 { last = pts[i].v; i += 1 }
            out.append(last)
            t += 60
        }
        return out
    }
}

/// Card for the «Состояние системы» screen: last 24 hours and battery health by day.
struct HistoryCard: View {
    @ObservedObject var history: LongHistory
    @UIState private var key = "cpu"

    static let titles: [(String, String)] = [("cpu", "Процессор"), ("ram", "Память"), ("gpu", "Видеочип"),
                                             ("temp", "Температура"), ("netRx", "Загрузка сети"), ("netTx", "Отдача сети")]

    var body: some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("История за сутки", systemImage: "chart.xyaxis.line").font(.headline)
                    Spacer()
                    Picker("", selection: $key) {
                        ForEach(Self.titles, id: \.0) { Text(loc: $0.1).tag($0.0) }
                    }
                    .labelsHidden().pickerStyle(.segmented).frame(width: 560)
                }
                let values = history.dayValues(key)
                if values.count < 2 {
                    Text("История копится: точка в минуту, пока Mole GUI работает в строке меню.")
                        .font(.callout).foregroundStyle(Theme.secondary).frame(height: 90)
                } else {
                    let peak = values.max() ?? 1
                    AreaChart(values: values, maxValue: key == "cpu" || key == "ram" || key == "gpu" ? 100 : nil,
                              color: Screen.status.tint, height: 110, capacity: max(values.count, 2), minPeak: key == "temp" ? 60 : 1)
                    HStack {
                        Text("\(values.count / 60) ч \(values.count % 60) мин назад")
                        Spacer()
                        Text("макс. \(label(peak)) · сейчас \(label(values.last ?? 0))")
                        Spacer()
                        Text("сейчас")
                    }
                    .font(.caption).foregroundStyle(Theme.secondary)
                }
                if !history.battery.isEmpty {
                    Divider().overlay(Theme.raised)
                    Text("Здоровье батареи по дням").font(.subheadline.weight(.semibold))
                    let days = history.battery.keys.sorted().suffix(30)
                    HStack(alignment: .bottom, spacing: 3) {
                        ForEach(Array(days), id: \.self) { d in
                            let b = history.battery[d]!
                            VStack(spacing: 2) {
                                RoundedRectangle(cornerRadius: 2).fill(Color(hex: 0x7CE38B))
                                    .frame(width: 12, height: max(4, CGFloat(b.health - 60) * 1.6))
                                    .help("\(d): здоровье \(b.health) %, циклов \(b.cycles)")
                            }
                        }
                        Spacer()
                        if let last = days.last, let b = history.battery[last] {
                            Text("сейчас \(b.health) %, циклов \(b.cycles)").font(.caption).foregroundStyle(Theme.secondary)
                        }
                    }
                    .frame(height: 70, alignment: .bottom)
                }
            }
        }
        .onAppear { history.reload() }
    }

    func label(_ v: Double) -> String {
        switch key {
        case "temp": return "\(Int(v)) °C"
        case "netRx", "netTx": return Speed.text(v)
        default: return Fmt.percent(v)
        }
    }
}

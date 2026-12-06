import SwiftUI

/// `mo status --json` snapshot (fields this app shows; everything optional so a newer Mole still decodes).
struct StatusSnapshot: Decodable {
    struct Hardware: Decodable { var model: String?; var cpu_model: String?; var total_ram: String?; var disk_size: String?; var os_version: String? }
    struct CPU: Decodable { var usage: Double?; var per_core: [Double]?; var load1: Double?; var load5: Double?; var load15: Double?; var p_core_count: Int?; var e_core_count: Int? }
    struct Memory: Decodable { var used: Int64?; var total: Int64?; var available: Int64?; var used_percent: Double?; var swap_used: Int64?; var swap_total: Int64?; var cached: Int64?; var pressure: String? }
    struct DiskInfo: Decodable { var mount: String?; var used: Int64?; var total: Int64?; var used_percent: Double?; var external: Bool?; var smart_status: String? }
    struct DiskIO: Decodable { var read_rate: Double?; var write_rate: Double? }
    struct Net: Decodable { var name: String?; var rx_rate_mbs: Double?; var tx_rate_mbs: Double?; var ip: String? }
    struct Battery: Decodable { var percent: Int?; var status: String?; var time_left: String?; var health: String?; var cycle_count: Int?; var capacity: Int? }
    struct Thermal: Decodable { var cpu_temp: Double?; var battery_temp: Double?; var battery_power: Double?; var system_power: Double? }
    struct Proc: Decodable, Identifiable { var pid: Int; var name: String?; var cpu: Double?; var memory: Double?; var memory_bytes: Int64?; var id: Int { pid } }
    struct Proxy: Decodable { var enabled: Bool?; var type: String?; var host: String? }

    var host: String?
    var uptime: String?
    var procs: Int?
    var hardware: Hardware?
    var health_score: Int?
    var health_score_msg: String?
    var cpu: CPU?
    var memory: Memory?
    var disks: [DiskInfo]?
    var disk_io: DiskIO?
    var network: [Net]?
    var batteries: [Battery]?
    var thermal: Thermal?
    var top_processes: [Proc]?
    var trash_size: Int64?
    var proxy: Proxy?
    var zombie_count: Int?
}

@MainActor
final class StatusModel: ObservableObject {
    @Published var snapshot: StatusSnapshot?
    @Published var rxHistory: [Double] = []
    @Published var txHistory: [Double] = []
    @Published var cpuHistory: [Double] = []
    @Published var error: String?
    @Published var live = false
    private var watch: MoleJob?

    func refreshOnce() {
        Task {
            let out = await MoleJob(args: ["status", "--json"]).run()
            if let s = decode(out.stdout) { apply(s) } else { error = out.stderr.isEmpty ? "Mole не вернул данные" : out.stderr }
        }
    }

    /// Streams `mo status --watch --interval 2s` (NDJSON) while the screen is open.
    func startWatching() {
        guard watch == nil else { return }
        live = true
        let job = MoleJob(args: ["status", "--watch", "--interval", "2s"]) { [weak self] line in
            guard let self, line.hasPrefix("{"), let s = self.decode(line) else { return }
            self.apply(s)
        }
        watch = job
        Task {
            _ = await job.run()
            if self.watch === job { self.watch = nil; self.live = false }
        }
    }

    func stopWatching() {
        watch?.cancel()
        watch = nil
        live = false
    }

    private func decode(_ text: String) -> StatusSnapshot? {
        try? JSONDecoder().decode(StatusSnapshot.self, from: Data(text.utf8))
    }

    private func apply(_ s: StatusSnapshot) {
        snapshot = s
        error = nil
        let net = s.network?.first { ($0.ip ?? "").isEmpty == false } ?? s.network?.first
        push(&rxHistory, net?.rx_rate_mbs ?? 0)
        push(&txHistory, net?.tx_rate_mbs ?? 0)
        push(&cpuHistory, s.cpu?.usage ?? 0)
    }

    private func push(_ arr: inout [Double], _ v: Double) {
        arr.append(v)
        if arr.count > 60 { arr.removeFirst(arr.count - 60) }
    }
}

struct StatusView: View {
    @EnvironmentObject var model: StatusModel
    @EnvironmentObject var system: SystemMonitor

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    ScreenHeader(screen: .status, subtitle: subtitle)
                    if model.live {
                        Label("обновляется каждые 2 с", systemImage: "dot.radiowaves.left.and.right")
                            .font(.caption).foregroundStyle(.white.opacity(0.6))
                    }
                }
                if let s = model.snapshot { content(s) }
                else if let e = model.error { Text(e).foregroundStyle(.orange) }
                else { Spinner(label: "Mole собирает данные о системе…").padding(.top, 40).frame(maxWidth: .infinity) }
            }
            .padding(24)
        }
        .onAppear { model.startWatching() }
        .onDisappear { model.stopWatching() }
    }

    var subtitle: String {
        guard let s = model.snapshot, let hw = s.hardware else { return "Данные от mo status" }
        return [hw.model, hw.cpu_model, units(hw.total_ram), hw.os_version].compactMap { $0 }.joined(separator: " · ")
    }

    func content(_ s: StatusSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HistoryCard(history: system.longHistory)
            HStack(alignment: .top, spacing: 14) {
                healthCard(s).frame(width: 260)
                VStack(spacing: 14) {
                    HStack(spacing: 14) { cpuCard(s); memoryCard(s) }.fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 14) { diskCard(s); networkCard(s) }.fixedSize(horizontal: false, vertical: true)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 14) {
                processesCard(s)
                VStack(spacing: 14) { batteryCard(s); systemCard(s) }.frame(width: 320)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    func healthCard(_ s: StatusSnapshot) -> some View {
        let score = Double(s.health_score ?? 0)
        let tint: Color = score >= 80 ? Color(hex: 0x2FD39A) : (score >= 60 ? .yellow : .orange)
        return Card(stretch: true) {
            VStack(spacing: 14) {
                Text("Общее состояние").font(.headline)
                ZStack {
                    Ring(fraction: score / 100, tint: tint, lineWidth: 16).frame(width: 170, height: 170)
                    VStack(spacing: 0) {
                        Text("\(Int(score))").font(.system(size: 52, weight: .heavy, design: .rounded))
                        Text(RU.health(s.health_score_msg ?? "")).foregroundStyle(tint).fontWeight(.semibold)
                    }
                }
                if let note = RU.healthNote(s.health_score_msg ?? "") {
                    Text("Снижает оценку: \(note)").font(.caption).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
                }
                VStack(spacing: 4) {
                    Text("Работает без перезагрузки: \(uptimeRU(s.uptime))").font(.caption)
                    Text("Процессов: \(s.procs ?? 0)\((s.zombie_count ?? 0) > 0 ? " · зависших: \(s.zombie_count!)" : "")").font(.caption)
                }
                .foregroundStyle(.white.opacity(0.65))
            }
            .frame(maxWidth: .infinity)
        }
    }

    func cpuCard(_ s: StatusSnapshot) -> some View {
        Card(padding: 14, stretch: true) {
            VStack(alignment: .leading, spacing: 8) {
                header("Процессор", "cpu", Fmt.percent(s.cpu?.usage ?? 0), Color(hex: 0xFFB547))
                Sparkline(values: model.cpuHistory, maxValue: 100, tint: Color(hex: 0xFFB547)).frame(height: 34)
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(Array((s.cpu?.per_core ?? []).enumerated()), id: \.offset) { _, v in
                        VStack { Spacer(minLength: 0); RoundedRectangle(cornerRadius: 2).fill(Color(hex: 0xFFB547).opacity(0.85)).frame(height: max(2, 30 * v / 100)) }
                    }
                }
                .frame(height: 30)
                Text("Нагрузка: \(load(s.cpu?.load1)) · \(load(s.cpu?.load5)) · \(load(s.cpu?.load15)) · ядер \(s.cpu?.p_core_count ?? 0)P + \(s.cpu?.e_core_count ?? 0)E")
                    .font(.caption).foregroundStyle(.white.opacity(0.6))
            }
        }
    }

    func memoryCard(_ s: StatusSnapshot) -> some View {
        let m = s.memory
        return Card(padding: 14, stretch: true) {
            VStack(alignment: .leading, spacing: 8) {
                header("Память", "memorychip", Fmt.percent(m?.used_percent ?? 0), Color(hex: 0x6FB7FF))
                Bar(fraction: (m?.used_percent ?? 0) / 100, tint: Color(hex: 0x6FB7FF), height: 10)
                Text("Занято \(Fmt.bytes(m?.used ?? 0)) из \(Fmt.bytes(m?.total ?? 0)) · доступно \(Fmt.bytes(m?.available ?? 0))")
                    .font(.caption).foregroundStyle(.white.opacity(0.7))
                Text("Своп \(Fmt.bytes(m?.swap_used ?? 0)) из \(Fmt.bytes(m?.swap_total ?? 0)) · давление: \(pressureRU(m?.pressure))")
                    .font(.caption).foregroundStyle(.white.opacity(0.6))
            }
        }
    }

    func diskCard(_ s: StatusSnapshot) -> some View {
        let d = s.disks?.first { $0.mount == "/" } ?? s.disks?.first
        return Card(padding: 14, stretch: true) {
            VStack(alignment: .leading, spacing: 8) {
                header("Диск", "internaldrive", Fmt.percent(d?.used_percent ?? 0), Color(hex: 0xB49BFF))
                Bar(fraction: (d?.used_percent ?? 0) / 100, tint: Color(hex: 0xB49BFF), height: 10)
                Text("Занято \(Fmt.bytes(d?.used ?? 0)) из \(Fmt.bytes(d?.total ?? 0)) · SMART: \(d?.smart_status == "verified" ? "в порядке" : (d?.smart_status ?? "—"))")
                    .font(.caption).foregroundStyle(.white.opacity(0.7))
                Text("Чтение \(rate(s.disk_io?.read_rate)) · запись \(rate(s.disk_io?.write_rate))")
                    .font(.caption).foregroundStyle(.white.opacity(0.6))
            }
        }
    }

    func networkCard(_ s: StatusSnapshot) -> some View {
        let net = s.network?.first { ($0.ip ?? "").isEmpty == false } ?? s.network?.first
        let peak = max((model.rxHistory + model.txHistory).max() ?? 0.01, 0.01)
        return Card(padding: 14, stretch: true) {
            VStack(alignment: .leading, spacing: 8) {
                header("Сеть", "network", net?.name ?? "—", Color(hex: 0x52E0D3))
                ZStack {
                    Sparkline(values: model.rxHistory, maxValue: peak, tint: Color(hex: 0x52E0D3))
                    Sparkline(values: model.txHistory, maxValue: peak, tint: Color(hex: 0xFF8FB1))
                }.frame(height: 34)
                Text("↓ \(Fmt.number(net?.rx_rate_mbs ?? 0, digits: 2)) МБ/с · ↑ \(Fmt.number(net?.tx_rate_mbs ?? 0, digits: 2)) МБ/с · IP \(net?.ip ?? "—")")
                    .font(.caption).foregroundStyle(.white.opacity(0.7))
                if s.proxy?.enabled == true {
                    Text("Прокси/VPN: \(s.proxy?.type ?? "") \(s.proxy?.host ?? "")").font(.caption).foregroundStyle(.white.opacity(0.6))
                }
            }
        }
    }

    func processesCard(_ s: StatusSnapshot) -> some View {
        Card(padding: 14, stretch: true) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Самые активные процессы").font(.headline)
                HStack { Text("Процесс"); Spacer(); Text("ЦП").frame(width: 60, alignment: .trailing); Text("Память").frame(width: 80, alignment: .trailing) }
                    .font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.5))
                ForEach((s.top_processes ?? []).prefix(8)) { p in
                    HStack {
                        Text(p.name ?? "?").lineLimit(1)
                        Text("\(p.pid)").font(.caption2).foregroundStyle(.white.opacity(0.4))
                        Spacer()
                        Text(Fmt.percent(p.cpu ?? 0)).frame(width: 60, alignment: .trailing).monospacedDigit()
                        Text(Fmt.bytes(p.memory_bytes ?? 0)).frame(width: 80, alignment: .trailing).monospacedDigit()
                    }
                    .font(.callout)
                }
            }
        }
    }

    @ViewBuilder func batteryCard(_ s: StatusSnapshot) -> some View {
        if let b = s.batteries?.first {
            Card(padding: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    header("Батарея", "battery.75percent", "\(b.percent ?? 0) %", Color(hex: 0x7CE38B))
                    Bar(fraction: Double(b.percent ?? 0) / 100, tint: Color(hex: 0x7CE38B), height: 10)
                    Text("\(batteryStatusRU(b.status))\((b.time_left ?? "").isEmpty ? "" : ", осталось \(b.time_left!)")").font(.caption)
                    Text("Ёмкость \(b.capacity ?? 0) % · циклов \(b.cycle_count ?? 0) · \(b.health == "Good" ? "исправна" : (b.health ?? ""))")
                        .font(.caption).foregroundStyle(.white.opacity(0.6))
                }
            }
        }
    }

    func systemCard(_ s: StatusSnapshot) -> some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Система").font(.headline)
                row("Компьютер", s.hardware?.model)
                row("Чип", s.hardware?.cpu_model)
                row("Память", units(s.hardware?.total_ram))
                row("Диск", units(s.hardware?.disk_size))
                row("macOS", s.hardware?.os_version)
                row("Температура батареи", s.thermal?.battery_temp.map { Fmt.number($0, digits: 1) + " °C" })
            }
        }
    }

    func row(_ k: String, _ v: String?) -> some View {
        HStack { Text(k).foregroundStyle(.white.opacity(0.6)); Spacer(); Text(v ?? "—") }.font(.caption)
    }

    func header(_ title: String, _ symbol: String, _ value: String, _ tint: Color) -> some View {
        HStack {
            Label(title, systemImage: symbol).font(.subheadline.weight(.semibold)).foregroundStyle(tint)
            Spacer()
            Text(value).font(.system(size: 20, weight: .bold, design: .rounded)).monospacedDigit()
        }
    }

    func load(_ v: Double?) -> String { Fmt.number(v ?? 0, digits: 2) }
    func rate(_ v: Double?) -> String { Fmt.number(v ?? 0, digits: 1) + " МБ/с" }

    /// "8.0 GB" → "8,0 ГБ" for Mole's hardware strings.
    func units(_ s: String?) -> String? {
        s.map { $0.replacingOccurrences(of: ".", with: ",").replacingOccurrences(of: " GB", with: " ГБ").replacingOccurrences(of: " TB", with: " ТБ") }
    }

    func uptimeRU(_ s: String?) -> String {
        (s ?? "—").replacingOccurrences(of: "d", with: " дн").replacingOccurrences(of: "h", with: " ч").replacingOccurrences(of: "m", with: " мин")
    }

    func pressureRU(_ s: String?) -> String {
        switch s { case "normal": return "нормальное"; case "warning", "warn": return "повышенное"; case "critical": return "критическое"; default: return s ?? "—" }
    }

    func batteryStatusRU(_ s: String?) -> String {
        switch s { case "discharging": return "Разряжается"; case "charging": return "Заряжается"; case "charged": return "Заряжена"; case "AC attached": return "От сети"; default: return s ?? "" }
    }
}

struct Sparkline: View {
    let values: [Double]
    let maxValue: Double
    let tint: Color
    var body: some View {
        GeometryReader { geo in
            let pts = values.enumerated().map { i, v in
                CGPoint(x: geo.size.width * CGFloat(i) / CGFloat(max(values.count - 1, 1)),
                        y: geo.size.height * (1 - CGFloat(min(v / max(maxValue, 0.0001), 1))))
            }
            ZStack {
                Path { p in
                    guard let first = pts.first else { return }
                    p.move(to: CGPoint(x: first.x, y: geo.size.height))
                    pts.forEach { p.addLine(to: $0) }
                    p.addLine(to: CGPoint(x: pts.last!.x, y: geo.size.height))
                }.fill(LinearGradient(colors: [tint.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom))
                Path { p in
                    guard let first = pts.first else { return }
                    p.move(to: first)
                    pts.dropFirst().forEach { p.addLine(to: $0) }
                }.stroke(tint, lineWidth: 1.6)
            }
        }
    }
}

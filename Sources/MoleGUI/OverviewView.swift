import SwiftUI

struct OverviewView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var clean: CleanModel
    @EnvironmentObject var status: StatusModel
    @EnvironmentObject var monitor: SystemMonitor
    @UIState private var free = Disk.free()
    @UIState private var total = Disk.total()

    var reclaimable: (Int64, String)? {
        if let scan = clean.scan, clean.phase == .preview {
            return (clean.selectedBytes, "по проверке в \(scan.date.formatted(date: .omitted, time: .shortened))")
        }
        if let last = clean.lastSummary {
            return (last.bytes, "по прошлой проверке, \(last.date.formatted(date: .abbreviated, time: .shortened))")
        }
        return nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ScreenHeader(screen: .overview, subtitle: "Диск, мусор и состояние Mac на одном экране")
                HStack(alignment: .top, spacing: 18) {
                    diskCard
                    reclaimCard
                }
                .frame(height: 300)
                healthStrip
                DiskTrendCard(history: monitor.longHistory)
                quickLinks
                ProtectedNote()
            }
            .padding(24)
        }
        .onAppear {
            free = Disk.free(); total = Disk.total()
            if status.snapshot == nil { status.refreshOnce() }
        }
    }

    var diskCard: some View {
        let used = max(total - free, 0)
        let fraction = total > 0 ? Double(used) / Double(total) : 0
        return Card {
            HStack(spacing: 26) {
                ZStack {
                    Ring(fraction: fraction, tint: Screen.overview.tint, lineWidth: 18).frame(width: 190, height: 190)
                    VStack(spacing: 2) {
                        Text(Fmt.bytes(free)).font(.system(size: 30, weight: .bold, design: .rounded))
                        Text("свободно").foregroundStyle(.white.opacity(0.65))
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("Macintosh HD").font(.title3.weight(.bold))
                    legend(color: Screen.overview.tint, title: "Занято", value: Fmt.bytes(used))
                    legend(color: .white.opacity(0.2), title: "Свободно", value: Fmt.bytes(free))
                    legend(color: .clear, title: "Всего", value: Fmt.bytes(total))
                    Button("Что занимает место?") { app.screen = .analyze }.buttonStyle(PillButtonStyle())
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    func legend(color: Color, title: String, value: String) -> some View {
        HStack(spacing: 8) {
            Circle().fill(color).frame(width: 9, height: 9)
            Text(loc: title).foregroundStyle(.white.opacity(0.7)).frame(width: 74, alignment: .leading)
            Text(value).fontWeight(.semibold).monospacedDigit()
        }
    }

    var reclaimCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Label("Можно освободить", systemImage: "sparkles").font(.headline).foregroundStyle(Screen.clean.tint)
                if clean.phase == .scanning {
                    Spinner(label: "Mole проверяет… \(Int(clean.progress * 100)) %")
                    Text("Только просмотр, ничего не удаляется.").font(.caption).foregroundStyle(.white.opacity(0.6))
                } else if let r = reclaimable {
                    Text(Fmt.bytes(r.0)).font(.system(size: 44, weight: .heavy, design: .rounded))
                        .foregroundStyle(LinearGradient(colors: [Screen.clean.tint, .white], startPoint: .leading, endPoint: .trailing))
                    Text(r.1).font(.caption).foregroundStyle(.white.opacity(0.6))
                } else {
                    Text("Ещё не проверено").font(.system(size: 28, weight: .bold, design: .rounded))
                    Text("Нажмите «Проверить»: Mole покажет, что можно удалить, ничего не трогая.")
                        .font(.callout).foregroundStyle(.white.opacity(0.65))
                }
                Spacer()
                HStack {
                    Button(clean.scan == nil ? "Проверить" : "Проверить заново") {
                        app.screen = .clean
                        clean.startScan()
                    }
                    .buttonStyle(PillButtonStyle(tint: Screen.clean.tint, prominent: true))
                    .disabled(clean.busy)
                    if clean.scan != nil {
                        Button("К очистке") { app.screen = .clean }.buttonStyle(PillButtonStyle())
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(width: 330)
    }

    var healthStrip: some View {
        let s = status.snapshot
        return HStack(spacing: 12) {
            StatTile(title: "Состояние", value: s.map { "\($0.health_score ?? 0) / 100" } ?? "…",
                     caption: s?.health_score_msg.map(RU.health) ?? "Mole собирает данные", symbol: "heart.fill", tint: Screen.status.tint)
            StatTile(title: "Память", value: s?.memory.map { Fmt.percent($0.used_percent ?? 0) } ?? "…",
                     caption: s?.memory.map { "\(Fmt.bytes($0.used ?? 0)) из \(Fmt.bytes($0.total ?? 0))" } ?? "",
                     symbol: "memorychip", tint: Color(hex: 0x6FB7FF))
            StatTile(title: "Процессор", value: s?.cpu.map { Fmt.percent($0.usage ?? 0) } ?? "…",
                     caption: s?.hardware?.cpu_model ?? "", symbol: "cpu", tint: Color(hex: 0xFFB547))
            StatTile(title: "Корзина", value: s?.trash_size.map { Fmt.bytes($0) } ?? "…",
                     caption: "очищается вместе с мусором", symbol: "trash", tint: Color(hex: 0xB49BFF))
            if let b = s?.batteries?.first {
                StatTile(title: "Батарея", value: "\(b.percent ?? 0) %", caption: "здоровье \(b.capacity ?? 0) %, циклов \(b.cycle_count ?? 0)",
                         symbol: "battery.75percent", tint: Color(hex: 0x7CE38B))
            }
        }
        .onTapGesture { app.screen = .status }
    }

    var quickLinks: some View {
        HStack(spacing: 12) {
            link(.clean, "Очистить мусор", "Кэши, журналы, Корзина, кэши разработчика")
            link(.analyze, "Найти, что занимает место", "Самые большие папки и файлы")
            link(.uninstall, "Удалить программы", "Вместе с их остатками, через Корзину")
        }
    }

    func link(_ screen: Screen, _ title: String, _ caption: String) -> some View {
        Button { app.screen = screen } label: {
            Card(padding: 14) {
                HStack(spacing: 12) {
                    AppIconTile(symbol: screen.symbol, tint: screen.tint, size: 36)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(loc: title).font(.system(size: 14, weight: .semibold))
                        Text(loc: caption).font(.caption).foregroundStyle(.white.opacity(0.6))
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.white.opacity(0.4))
                }
            }
        }
        .buttonStyle(.plain)
    }
}

/// Free space over the last 30 days and when it runs out at this pace.
struct DiskTrendCard: View {
    @ObservedObject var history: LongHistory

    var body: some View {
        let days: [(String, Int64)] = (0..<30).reversed().map { i in
            let d = Calendar.current.date(byAdding: .day, value: -i, to: Date()) ?? Date()
            let key = LongHistory.day(d)
            return (key, history.diskFree[key] ?? -1)
        }
        let known = days.filter { $0.1 >= 0 }
        let top = Double(known.map(\.1).max() ?? 1)
        let low = Double(known.map(\.1).min() ?? 0)
        let floor = max(0, low - (top - low) * 0.5 - 1)
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Свободное место за 30 дней", systemImage: "chart.bar.xaxis").font(.headline)
                    Spacer()
                    Text(forecast).font(.callout).foregroundStyle(forecastColor)
                }
                if known.count < 2 {
                    Text("История копится: Mole GUI записывает свободное место раз в день, пока работает в строке меню. Прогноз появится через 5 дней.")
                        .font(.callout).foregroundStyle(.white.opacity(0.6))
                }
                HStack(alignment: .bottom, spacing: 4) {
                    ForEach(days, id: \.0) { key, v in
                        RoundedRectangle(cornerRadius: 3)
                            .fill(v < 0 ? Color.white.opacity(0.06) : Screen.overview.tint.opacity(0.85))
                            .frame(maxWidth: .infinity)
                            .frame(height: v < 0 ? 4 : max(6, CGFloat((Double(v) - floor) / max(top - floor, 1)) * 80))
                            .help(v < 0 ? "\(key): нет данных" : "\(key): свободно \(Fmt.bytes(v))")
                    }
                }
                .frame(height: 82, alignment: .bottom)
                HStack {
                    Text("30 дней назад")
                    Spacer()
                    if let last = known.last { Text("сегодня: \(Fmt.bytes(last.1))") }
                }
                .font(.caption).foregroundStyle(.white.opacity(0.55))
            }
        }
    }

    var forecast: String {
        guard let t = history.diskTrend() else { return "прогноз — когда накопится 5 дней" }
        let perDay = Fmt.bytes(Int64(abs(t.perDay)))
        if let left = t.daysLeft {
            return "−\(perDay) в день: места хватит примерно на \(Fmt.plural(left, "день", "дня", "дней"))"
        }
        return t.perDay >= 0 ? "место не убывает (+\(perDay) в день)" : "убывает медленно (−\(perDay) в день)"
    }

    var forecastColor: Color {
        guard let left = history.diskTrend()?.daysLeft else { return .white.opacity(0.6) }
        return left < 30 ? Color(hex: 0xFF6B6B) : (left < 90 ? .yellow : .white.opacity(0.7))
    }
}

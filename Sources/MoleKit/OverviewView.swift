import SwiftUI

struct OverviewView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var clean: CleanModel
    @EnvironmentObject var status: StatusModel
    @EnvironmentObject var monitor: SystemMonitor
    @UIState private var free = Disk.free()
    @UIState private var total = Disk.total()

    /// Junk found by the open preview or, before one, by the last preview Mole saved.
    var reclaimable: (bytes: Int64, date: Date)? {
        if let scan = clean.scan, clean.phase == .preview { return (clean.selectedBytes, scan.date) }
        return clean.lastSummary
    }

    /// The same junk by section, biggest first.
    var parts: [(title: String, bytes: Int64)] {
        if let scan = clean.scan, clean.phase == .preview {
            return scan.categories.filter { $0.hasWork && !$0.isHintOnly }
                .map { (title: $0.info.title, bytes: clean.bytes($0, selectedOnly: true)) }
                .filter { $0.bytes > 0 }.sorted { $0.bytes > $1.bytes }
        }
        return clean.lastParts.map { (title: RU.section($0.name).title, bytes: $0.bytes) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Theme.gap) {
                ScreenHeader(screen: .overview, subtitleText: summary) { headerAction }
                HStack(alignment: .top, spacing: Theme.gap) {
                    diskCard
                    reclaimCard
                }
                .fixedSize(horizontal: false, vertical: true)
                healthStrip
                DiskTrendCard(history: monitor.longHistory)
                quickLinks
            }
            .padding(.horizontal, 28).padding(.top, 28).padding(.bottom, 24)
        }
        .onAppear {
            free = Disk.free(); total = Disk.total()
            if status.snapshot == nil { status.refreshOnce() }
        }
    }

    // MARK: Header

    var summary: Text {
        let junk = reclaimable.map { Text("Можно освободить \(Fmt.bytes($0.bytes)).") } ?? Text("Мусор ещё не искали.")
        guard let score = status.snapshot?.health_score else { return junk }
        let state = score >= 80 ? Text("Mac в порядке.") : (score >= 60 ? Text("Есть что улучшить.") : Text("Mac нужна помощь."))
        return state + Text(verbatim: " ") + junk
    }

    var headerAction: some View {
        HStack(spacing: 12) {
            if clean.phase == .scanning {
                Spinner(label: "Mole проверяет… \(Int(clean.progress * 100)) %")
            } else if let r = reclaimable {
                Text(checked(r.date)).font(.system(size: 13)).foregroundStyle(Theme.tertiary)
            }
            Button(reclaimable == nil ? "Найти мусор" : "Посмотреть мусор") {
                app.screen = .clean
                if reclaimable == nil { clean.startScan() }
            }
            .buttonStyle(PillButtonStyle(tint: Screen.overview.tint, prominent: true))
            .disabled(clean.busy)
        }
    }

    func checked(_ date: Date) -> LocalizedStringKey {
        let time = date.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(date) { return "проверено сегодня в \(time)" }
        if Calendar.current.isDateInYesterday(date) { return "проверено вчера в \(time)" }
        return "проверено \(date.formatted(date: .abbreviated, time: .shortened))"
    }

    // MARK: Disk and junk

    var diskCard: some View {
        let used = max(total - free, 0)
        let fraction = total > 0 ? Double(used) / Double(total) : 0
        return Card(padding: 20, stretch: true) {
            HStack(spacing: 24) {
                ZStack {
                    Ring(fraction: fraction, tint: Screen.overview.tint, lineWidth: 12).frame(width: 136, height: 136)
                    VStack(spacing: 0) {
                        Text(Fmt.bytes(free)).font(.system(size: 22, weight: .bold)).monospacedDigit().foregroundStyle(Theme.strong)
                        Text("свободно").font(.system(size: 12)).foregroundStyle(Theme.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Macintosh HD").font(.system(size: 15, weight: .semibold))
                    Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 4) {
                        legend("Занято", Fmt.bytes(used))
                        legend("Свободно", Fmt.bytes(free))
                        legend("Всего", Fmt.bytes(total))
                    }
                    Button("Что занимает место") { app.screen = .analyze }
                        .buttonStyle(PillButtonStyle()).padding(.top, 4)
                }
                Spacer(minLength: 0)
            }
        }
    }

    func legend(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(loc: title).foregroundStyle(Theme.secondary)
            Text(value).monospacedDigit().gridColumnAlignment(.trailing)
        }
        .font(.system(size: 13))
    }

    var reclaimCard: some View {
        let shown = Array(parts.prefix(3))
        let rest = parts.dropFirst(3)
        let restBytes = rest.reduce(Int64(0)) { $0 + $1.bytes }
        return Card(padding: 20, stretch: true) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Можно освободить").foregroundStyle(Theme.secondary)
                    Spacer()
                    if let r = reclaimable {
                        Text(Fmt.bytes(r.bytes)).font(.system(size: 28, weight: .bold)).monospacedDigit().foregroundStyle(Theme.strong)
                    }
                }
                if clean.phase == .scanning {
                    Spinner(label: "Только просмотр, ничего не удаляется.")
                } else if reclaimable == nil {
                    Text("Ещё не проверено").font(.system(size: 20, weight: .semibold))
                    Text("Mole покажет, что можно удалить, ничего не трогая. Это займёт около минуты.")
                        .font(.system(size: 13)).foregroundStyle(Theme.secondary)
                } else if !parts.isEmpty {
                    SegmentBar(values: shown.map(\.bytes) + (restBytes > 0 ? [restBytes] : []), tint: Screen.overview.tint)
                    VStack(spacing: 6) {
                        ForEach(shown, id: \.title) { p in partRow(Text(loc: p.title), p.bytes) }
                        if restBytes > 0 { partRow(Text("Ещё \(Fmt.plural(rest.count, "место", "места", "мест"))"), restBytes) }
                    }
                    .font(.system(size: 13))
                }
            }
        }
        .onTapGesture { app.screen = .clean }
    }

    func partRow(_ title: Text, _ bytes: Int64) -> some View {
        HStack {
            title.foregroundStyle(Theme.text.opacity(0.85)).lineLimit(1)
            Spacer(minLength: 12)
            Text(Fmt.bytes(bytes)).monospacedDigit()
        }
    }

    // MARK: Numbers

    var healthStrip: some View {
        let s = status.snapshot
        return HStack(spacing: 12) {
            StatTile(title: "Состояние", value: s.map { "\($0.health_score ?? 0) / 100" } ?? "…",
                     caption: s?.health_score_msg.map(RU.health) ?? "Mole собирает данные", symbol: "heart", tint: nil)
            StatTile(title: "Память", value: s?.memory.map { Fmt.percent($0.used_percent ?? 0) } ?? "…",
                     caption: s?.memory.map { "\(Fmt.bytes($0.used ?? 0)) из \(Fmt.bytes($0.total ?? 0))" } ?? "",
                     symbol: "memorychip", tint: nil)
            StatTile(title: "Процессор", value: s?.cpu.map { Fmt.percent($0.usage ?? 0) } ?? "…",
                     caption: s?.hardware?.cpu_model ?? "", symbol: "cpu", tint: nil)
            StatTile(title: "Корзина", value: s?.trash_size.map { Fmt.bytes($0) } ?? "…",
                     caption: "входит в мусор", symbol: "trash", tint: nil)
            if let b = s?.batteries?.first {
                StatTile(title: "Батарея", value: "\(b.percent ?? 0) %", caption: "здоровье \(b.capacity ?? 0) %, циклов \(b.cycle_count ?? 0)",
                         symbol: "battery.75percent", tint: nil)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { app.screen = .status }
        .help("Подробнее — в «Состоянии системы»")
    }

    var quickLinks: some View {
        HStack(spacing: 12) {
            QuickLink(screen: .clean, title: "Очистка", note: reclaimable.map { Fmt.bytes($0.bytes) } ?? "") { app.screen = .clean }
            QuickLink(screen: .analyze, title: "Анализ места", note: "") { app.screen = .analyze }
            QuickLink(screen: .uninstall, title: "Удаление программ", note: "") { app.screen = .uninstall }
        }
    }
}

/// A row-sized shortcut to another section.
struct QuickLink: View {
    let screen: Screen
    let title: String
    let note: String
    let action: () -> Void
    @UIState private var hover = false
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: screen.symbol).font(.system(size: 15, weight: .medium)).foregroundStyle(screen.tint).frame(width: 20)
                Text(loc: title).font(.system(size: 14, weight: .medium)).lineLimit(1).layoutPriority(1)
                Spacer(minLength: 8)
                if !note.isEmpty { Text(loc: note).font(.system(size: 13)).foregroundStyle(Theme.tertiary).lineLimit(1) }
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.tertiary)
            }
            .padding(.horizontal, 16).frame(minHeight: 54)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(hover ? Theme.hover : Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.cardBorder))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
    }
}

/// One bar split into parts, biggest first, each a lighter shade of the tint.
struct SegmentBar: View {
    let values: [Int64]
    let tint: Color
    var height: CGFloat = 8
    var body: some View {
        let total = max(values.reduce(0, +), 1)
        GeometryReader { geo in
            HStack(spacing: 2) {
                ForEach(Array(values.enumerated()), id: \.offset) { i, v in
                    tint.opacity(max(0.25, 1 - Double(i) * 0.25))
                        .frame(width: max(3, (geo.size.width - CGFloat(values.count - 1) * 2) * CGFloat(v) / CGFloat(total)))
                }
            }
        }
        .frame(height: height)
        .clipShape(Capsule())
        .accessibilityHidden(true)
    }
}

/// Free space over the last 30 days and when it runs out at this pace.
struct DiskTrendCard: View {
    @ObservedObject var history: LongHistory

    var body: some View {
        let days: [(key: String, date: Date, free: Int64)] = (0..<30).reversed().map { i in
            let d = Calendar.current.date(byAdding: .day, value: -i, to: Date()) ?? Date()
            let key = LongHistory.day(d)
            return (key, d, history.diskFree[key] ?? -1)
        }
        let known = days.filter { $0.free >= 0 }
        let top = Double(known.map(\.free).max() ?? 1)
        let low = Double(known.map(\.free).min() ?? 0)
        let floor = max(0, low - (top - low) * 0.5 - 1)
        Card(padding: 18) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Свободное место за 30 дней").font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Text(forecast).font(.system(size: 13)).foregroundStyle(forecastColor)
                }
                if known.count < 2 {
                    Text("История копится: свободное место записывается раз в день, пока работают показатели в строке меню. Прогноз появится через 5 дней.")
                        .font(.system(size: 13)).foregroundStyle(Theme.secondary)
                }
                HStack(alignment: .bottom, spacing: 4) {
                    ForEach(days, id: \.key) { day in
                        let last = day.key == known.last?.key
                        RoundedRectangle(cornerRadius: 3)
                            .fill(day.free < 0 ? Theme.raised : Screen.overview.tint.opacity(last ? 1 : 0.7))
                            .frame(maxWidth: .infinity)
                            .frame(height: day.free < 0 ? 4 : max(6, CGFloat((Double(day.free) - floor) / max(top - floor, 1)) * 90))
                            .help(day.free < 0 ? "\(day.key): нет данных" : "\(day.key): свободно \(Fmt.bytes(day.free))")
                    }
                }
                .frame(height: 92, alignment: .bottom)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text("Свободное место по дням"))
                HStack {
                    Text(days.first?.date.formatted(.dateTime.day().month()) ?? "")
                    Spacer()
                    if let first = known.first, known.count < 30 {
                        Text("данные собираются с \(first.date.formatted(.dateTime.day().month()))")
                        Spacer()
                    }
                    if let last = known.last { Text("сегодня · \(Fmt.bytes(last.free))") }
                }
                .font(.system(size: 12)).foregroundStyle(Theme.tertiary)
            }
        }
        .onAppear { history.reload() }
    }

    var forecast: LocalizedStringKey {
        guard let t = history.diskTrend() else { return "прогноз — когда накопится 5 дней" }
        let perDay = Fmt.bytes(Int64(abs(t.perDay)))
        if let left = t.daysLeft {
            return "−\(perDay) в день: места хватит примерно на \(Fmt.plural(left, "день", "дня", "дней"))"
        }
        return t.perDay >= 0 ? "не убывает · в среднем +\(perDay) в день" : "убывает медленно · −\(perDay) в день"
    }

    var forecastColor: Color {
        guard let left = history.diskTrend()?.daysLeft else { return Theme.secondary }
        return left < 30 ? Theme.danger : (left < 90 ? Theme.warning : Theme.secondary)
    }
}

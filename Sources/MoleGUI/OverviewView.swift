import SwiftUI

struct OverviewView: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var clean: CleanModel
    @EnvironmentObject var status: StatusModel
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
            Text(title).foregroundStyle(.white.opacity(0.7)).frame(width: 74, alignment: .leading)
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
                        Text(title).font(.system(size: 14, weight: .semibold))
                        Text(caption).font(.caption).foregroundStyle(.white.opacity(0.6))
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.white.opacity(0.4))
                }
            }
        }
        .buttonStyle(.plain)
    }
}

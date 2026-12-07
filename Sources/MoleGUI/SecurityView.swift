import SwiftUI

struct SecurityView: View {
    @EnvironmentObject var model: SecurityModel
    @EnvironmentObject var watchers: Watchers
    @UIState private var confirmTrash = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    ScreenHeader(screen: .security, subtitle: "Встроенные защиты macOS, следы заражения, подписи программ, опасные загрузки и слежение за автозапуском")
                    Button { model.refresh() } label: { Label("Проверить", systemImage: "arrow.clockwise") }
                        .buttonStyle(PillButtonStyle(tint: Screen.security.tint, prominent: true))
                }
                if let m = model.message {
                    Label(m, systemImage: "info.circle.fill").padding(10).frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.1)))
                }
                checksCard
                ThreatsCard()
                HStack(alignment: .top, spacing: 14) {
                    appsCard
                    VStack(spacing: 14) { watchCard; downloadsCard }
                }
            }
            .padding(24)
        }
        .onAppear { if model.checks.isEmpty { model.refresh() } }
        .alert("Переместить загрузки в Корзину?", isPresented: $confirmTrash) {
            Button("В Корзину", role: .destructive) { model.trashSelected() }
            Button("Отмена", role: .cancel) {}
        } message: { Text("Выбрано: \(model.selectedDownloads.count). Их можно вернуть из Корзины.") }
    }

    var checksCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Защиты macOS", systemImage: "shield.lefthalf.filled").font(.headline).foregroundStyle(Screen.security.tint)
                    Spacer()
                    if model.loading { ProgressView().controlSize(.small) }
                    let bad = model.checks.filter { $0.state == .bad || $0.state == .warn }.count
                    Text(model.checks.isEmpty ? "" : (bad == 0 ? "Всё в порядке" : "Требуют внимания: \(bad)"))
                        .foregroundStyle(bad == 0 ? .green : .yellow)
                }
                ForEach(model.checks) { c in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: icon(c.state)).font(.system(size: 20)).foregroundStyle(color(c.state)).frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(loc: c.title).font(.system(size: 14, weight: .semibold))
                                Spacer()
                                Text(c.detail).font(.callout).foregroundStyle(color(c.state)).multilineTextAlignment(.trailing)
                            }
                            if c.state != .ok && !c.advice.isEmpty {
                                Text(c.advice).font(.caption).foregroundStyle(.white.opacity(0.65)).textSelection(.enabled)
                            }
                        }
                    }
                    .padding(.vertical, 3)
                }
            }
        }
    }

    var appsCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Подписи программ", systemImage: "signature").font(.headline).foregroundStyle(Screen.security.tint)
                    Spacer()
                    if model.appsLoading { ProgressView().controlSize(.small) }
                    Button { model.checkApps() } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.plain)
                }
                ForEach(model.apps) { a in
                    HStack(spacing: 10) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: a.path)).resizable().frame(width: 24, height: 24)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(a.name).font(.system(size: 13, weight: .medium))
                            Text("\(a.signer) · \(a.verdict)").font(.caption).foregroundStyle(a.risky ? .orange : .white.opacity(0.55)).lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: a.risky ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                            .foregroundStyle(a.risky ? .orange : .green)
                    }
                }
                Text("Программа без подписи или отклонённая Gatekeeper — повод проверить, откуда она взялась.")
                    .font(.caption).foregroundStyle(.white.opacity(0.5))
            }
        }
    }

    var watchCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Label("Слежение", systemImage: "eye").font(.headline).foregroundStyle(Screen.security.tint)
                Toggle(isOn: $watchers.watchAutostart) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Новые объекты автозапуска")
                        Text("Уведомление, когда в LaunchAgents или LaunchDaemons появляется новый файл — так ставятся и программы, и вирусы.")
                            .font(.caption).foregroundStyle(.white.opacity(0.55))
                    }
                }
                Toggle(isOn: $watchers.watchTrash) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Программы в Корзине")
                        Text("Когда программу перетащили в Корзину, Mole GUI предложит найти её остатки.")
                            .font(.caption).foregroundStyle(.white.opacity(0.55))
                    }
                }
            }
            .toggleStyle(.switch)
        }
    }

    var downloadsCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Установщики и архивы в «Загрузках»", systemImage: "arrow.down.doc").font(.headline).foregroundStyle(Screen.security.tint)
                    Spacer()
                    Button("В Корзину…") { confirmTrash = true }
                        .buttonStyle(PillButtonStyle(tint: Color(hex: 0xFF6B6B), prominent: true)).disabled(model.selectedDownloads.isEmpty)
                }
                if model.downloads.isEmpty { Text("Ничего не найдено").foregroundStyle(.white.opacity(0.6)) }
                ForEach(model.downloads) { d in
                    let on = model.selectedDownloads.contains(d.path)
                    HStack(spacing: 8) {
                        CheckBox(state: on ? .on : .off, tint: Screen.security.tint) {
                            if on { model.selectedDownloads.remove(d.path) } else { model.selectedDownloads.insert(d.path) }
                        }
                        Image(nsImage: NSWorkspace.shared.icon(forFile: d.path)).resizable().frame(width: 20, height: 20)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(d.name).font(.system(size: 12.5)).lineLimit(1).truncationMode(.middle)
                            Text("\(d.date.formatted(date: .abbreviated, time: .omitted))\(d.quarantined ? " · скачан из интернета" : "")")
                                .font(.caption2).foregroundStyle(.white.opacity(0.5))
                        }
                        Spacer()
                        Text(Fmt.bytes(d.size)).font(.caption.monospacedDigit())
                        Button { revealInFinder(d.path) } label: { Image(systemName: "magnifyingglass").font(.caption) }.buttonStyle(.plain)
                    }
                }
            }
        }
    }

    func icon(_ s: SecurityCheck.State) -> String {
        switch s { case .ok: return "checkmark.shield.fill"; case .warn: return "exclamationmark.shield.fill"; case .bad: return "xmark.shield.fill"; case .unknown: return "questionmark.circle" }
    }

    func color(_ s: SecurityCheck.State) -> Color {
        switch s { case .ok: return .green; case .warn: return .yellow; case .bad: return Color(hex: 0xFF6B6B); case .unknown: return .white.opacity(0.6) }
    }
}

/// «Следы заражения»: findings from ThreatScan, worst first; notes for information folded away.
struct ThreatsCard: View {
    @EnvironmentObject var model: SecurityModel
    @UIState private var showInfo = false

    var body: some View {
        let main = model.threats.filter { $0.level != .info }
        let info = model.threats.filter { $0.level == .info }
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Следы заражения", systemImage: "ladybug").font(.headline).foregroundStyle(Screen.security.tint)
                    Spacer()
                    if model.loading { ProgressView().controlSize(.small) }
                    let danger = main.filter { $0.level == .danger }.count
                    if model.threatsCheckedAt != nil {
                        Text(main.isEmpty ? "Ничего подозрительного" : (danger > 0 ? "Опасно: \(danger)" : "Проверьте: \(main.count)"))
                            .foregroundStyle(main.isEmpty ? .green : (danger > 0 ? Color(hex: 0xFF6B6B) : .yellow))
                    }
                }
                Text("Файлы настроек Терминала, cron, скрипты входа, автозапуск под видом Apple, скрытые программы, процессы из временных папок, профили, hosts, прокси, DNS, ключи SSH и расширения браузеров. Только чтение: удаляете вы сами по подсказке.")
                    .font(.caption).foregroundStyle(.white.opacity(0.55))
                ForEach(main) { row($0) }
                if !info.isEmpty {
                    DisclosureGroup(isExpanded: $showInfo) {
                        VStack(alignment: .leading, spacing: 8) { ForEach(info) { row($0) } }.padding(.top, 6)
                    } label: {
                        Text("Для сведения: \(info.count)").font(.callout).foregroundStyle(.white.opacity(0.7))
                    }
                }
            }
        }
    }

    func row(_ f: ThreatFinding) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: f.level == .danger ? "xmark.octagon.fill" : (f.level == .warn ? "exclamationmark.triangle.fill" : "info.circle"))
                .font(.system(size: 18)).foregroundStyle(color(f.level)).frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(loc: f.title).font(.system(size: 13.5, weight: .semibold))
                    Spacer()
                    Text(f.location).font(.caption).foregroundStyle(.white.opacity(0.55)).lineLimit(1).truncationMode(.middle)
                    if let p = f.reveal {
                        Button { revealInFinder(p) } label: { Image(systemName: "magnifyingglass").font(.caption) }
                            .buttonStyle(.plain).help("Показать в Finder")
                    }
                }
                if !f.excerpt.isEmpty {
                    Text(f.excerpt).font(.system(size: 11, design: .monospaced)).foregroundStyle(.white.opacity(0.8))
                        .lineLimit(2).truncationMode(.tail).textSelection(.enabled)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Color.black.opacity(0.25)))
                }
                Text(f.why).font(.caption).foregroundStyle(.white.opacity(0.7))
                if !f.fix.isEmpty {
                    Text("Как убрать: " + f.fix).font(.caption).foregroundStyle(.white.opacity(0.55)).textSelection(.enabled)
                }
            }
        }
        .padding(.vertical, 3)
    }

    func color(_ l: ThreatFinding.Level) -> Color {
        switch l { case .danger: return Color(hex: 0xFF6B6B); case .warn: return .yellow; case .info: return .white.opacity(0.55) }
    }
}

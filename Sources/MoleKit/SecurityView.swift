import SwiftUI

struct SecurityView: View {
    @EnvironmentObject var model: SecurityModel
    @EnvironmentObject var watchers: Watchers
    @UIState private var confirmTrash = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ScreenHeader(screen: .security, subtitle: "Встроенные защиты macOS, подозрительные места, подписи программ и опасные загрузки") {
                    Button { model.refresh() } label: { Label("Проверить", systemImage: "arrow.clockwise") }
                        .buttonStyle(PillButtonStyle(tint: Screen.security.tint, prominent: true))
                }
                if let m = model.message {
                    Banner(m)
                }
                checksCard
                ThreatsCard()
                HStack(alignment: .top, spacing: 14) {
                    appsCard
                    VStack(spacing: 14) {
                        downloadsCard
                        Button { AppBridge.showSettings(.notifications) } label: {
                            Label("Слежение за автозапуском и Корзиной — в Настройках", systemImage: "eye")
                        }
                        .buttonStyle(PillButtonStyle(tint: Screen.security.tint))
                    }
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
                    Label("Защиты macOS", systemImage: "shield.lefthalf.filled").font(.headline).labelStyle(TileLabelStyle(tint: Screen.security.tint))
                    Spacer()
                    if model.loading { ProgressView().controlSize(.small) }
                    let bad = model.checks.filter { $0.state == .bad || $0.state == .warn }.count
                    Text(model.checks.isEmpty ? "" : (bad == 0 ? "Всё в порядке" : "Требуют внимания: \(bad)"))
                        .foregroundStyle(bad == 0 ? Theme.ok : Theme.warning)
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
                                Text(c.advice).font(.caption).foregroundStyle(Theme.secondary).textSelection(.enabled)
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
                    Label("Подписи программ", systemImage: "signature").font(.headline).labelStyle(TileLabelStyle(tint: Screen.security.tint))
                    Spacer()
                    if model.appsLoading { ProgressView().controlSize(.small) }
                    Button { model.checkApps() } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel(Text("Обновить")).buttonStyle(.plain)
                }
                ForEach(model.apps) { a in
                    HStack(spacing: 10) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: a.path)).resizable().frame(width: 24, height: 24)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(a.name).font(.system(size: 13, weight: .medium))
                            Text("\(a.signer) · \(a.verdict)").font(.caption).foregroundStyle(a.risky ? Theme.warning : Theme.secondary).lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: a.risky ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                            .foregroundStyle(a.risky ? Theme.warning : Theme.ok)
                    }
                }
                Text("Программа без подписи или отклонённая Gatekeeper — повод проверить, откуда она взялась.")
                    .font(.caption).foregroundStyle(Theme.tertiary)
            }
        }
    }

    var downloadsCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Установщики и архивы в «Загрузках»", systemImage: "arrow.down.doc").font(.headline).labelStyle(TileLabelStyle(tint: Screen.security.tint))
                    Spacer()
                    Button("В Корзину…") { confirmTrash = true }
                        .buttonStyle(PillButtonStyle(tint: Theme.danger, prominent: true)).disabled(model.selectedDownloads.isEmpty)
                }
                if model.downloads.isEmpty { Text("Ничего не найдено").foregroundStyle(Theme.secondary) }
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
                                .font(.caption2).foregroundStyle(Theme.tertiary)
                        }
                        Spacer()
                        Text(Fmt.bytes(d.size)).font(.caption.monospacedDigit())
                        Button { revealInFinder(d.path) } label: { Image(systemName: "magnifyingglass").font(.caption) }.accessibilityLabel(Text("Показать в Finder")).buttonStyle(.plain)
                    }
                }
            }
        }
    }

    func icon(_ s: SecurityCheck.State) -> String {
        switch s { case .ok: return "checkmark.shield.fill"; case .warn: return "exclamationmark.shield.fill"; case .bad: return "xmark.shield.fill"; case .unknown: return "questionmark.circle" }
    }

    func color(_ s: SecurityCheck.State) -> Color {
        switch s { case .ok: return Theme.ok; case .warn: return Theme.warning; case .bad: return Theme.danger; case .unknown: return Theme.secondary }
    }
}

/// «Подозрительные места»: findings from ThreatScan, worst first; notes for information folded away.
struct ThreatsCard: View {
    @EnvironmentObject var model: SecurityModel
    @UIState private var showInfo = false

    var body: some View {
        let main = model.threats.filter { $0.level != .info }
        let info = model.threats.filter { $0.level == .info }
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Подозрительные места", systemImage: "ladybug").font(.headline).labelStyle(TileLabelStyle(tint: Screen.security.tint))
                    Spacer()
                    if model.loading { ProgressView().controlSize(.small) }
                    let danger = main.filter { $0.level == .danger }.count
                    if model.threatsCheckedAt != nil {
                        Text(main.isEmpty ? "В проверенных местах ничего не найдено" : (danger > 0 ? "Опасно: \(danger)" : "Проверьте: \(main.count)"))
                            .foregroundStyle(main.isEmpty ? Screen.clean.tint : (danger > 0 ? Theme.danger : Theme.warning))
                    }
                }
                Text("Места, где обычно закрепляются вредоносные программы. Это не антивирус, и ничего не удаляется само.")
                    .font(.system(size: 13)).foregroundStyle(Theme.secondary)
                MoreInfo(text: Text("Проверка мест, где обычно закрепляются вредоносные программы: файлы настроек Терминала, cron, скрипты входа, автозапуск под видом Apple, скрытые программы, процессы из временных папок, профили, hosts, прокси, DNS, ключи SSH и расширения браузеров. Это не антивирус: «ничего не найдено» не значит, что Mac точно чист. Только чтение: удаляете вы сами по подсказке."),
                         title: "Что проверяется")
                ForEach(main) { row($0) }
                if !info.isEmpty {
                    DisclosureGroup(isExpanded: $showInfo) {
                        VStack(alignment: .leading, spacing: 8) { ForEach(info) { row($0) } }.padding(.top, 6)
                    } label: {
                        Text("Для сведения: \(info.count)").font(.callout).foregroundStyle(Theme.secondary)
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
                    Text(f.location).font(.caption).foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.middle)
                    if let p = f.reveal {
                        Button { revealInFinder(p) } label: { Image(systemName: "magnifyingglass").font(.caption) }.accessibilityLabel(Text("Показать в Finder"))
                            .buttonStyle(.plain).help("Показать в Finder")
                    }
                }
                if !f.excerpt.isEmpty {
                    Text(f.excerpt).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.text)
                        .lineLimit(2).truncationMode(.tail).textSelection(.enabled)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Color.black.opacity(0.25)))
                }
                Text(f.why).font(.caption).foregroundStyle(Theme.secondary)
                if !f.fix.isEmpty {
                    Text("Как убрать: " + f.fix).font(.caption).foregroundStyle(Theme.secondary).textSelection(.enabled)
                }
            }
        }
        .padding(.vertical, 3)
    }

    func color(_ l: ThreatFinding.Level) -> Color {
        switch l { case .danger: return Theme.danger; case .warn: return Theme.warning; case .info: return Theme.secondary }
    }
}

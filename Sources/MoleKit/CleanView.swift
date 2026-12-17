import SwiftUI

struct CleanView: View {
    @EnvironmentObject var model: CleanModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject var tools: MoleToolsModel
    @UIState private var systemConfirm = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScreenHeader(screen: .clean, subtitle: tools.tab == .caches ? subtitle : "Сначала список, удаление только после вашего подтверждения") {
                Picker("", selection: $tools.tab) {
                    ForEach(MoleTab.allCases) { Label(LocalizedStringKey($0.rawValue), systemImage: $0.symbol).tag($0) }
                }
                .labelsHidden().pickerStyle(.segmented).frame(maxWidth: 520)
                .disabled(model.busy)
            }
            if tools.tab != .caches {
                MoleToolsView()
            } else {
                switch model.phase {
                case .idle: idle
                case .scanning: running(title: "Mole ищет, что можно удалить…", note: "Только просмотр: ничего не удаляется.")
                case .preview: preview
                case .verifying: running(title: "Проверяю перед удалением…", note: "Mole ещё раз строит список с учётом снятых галочек: удалится только то, что вы видели. Пока ничего не удаляется.")
                case .cleaning: running(title: "Mole чистит выбранное…", note: "Не выключайте Mac. Остановить можно в любой момент.")
                case .done: done
                case .failed(let message): failed(message)
                }
            }
        }
        .padding(.horizontal, 28).padding(.top, 28).padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .sheet(isPresented: $model.showConfirm) { CleanConfirmSheet().environmentObject(model) }
        .alert("Системные кэши через Терминал", isPresented: $systemConfirm) {
            Button("Открыть Терминал") { TerminalLauncher.systemClean(excluding: model.exclusionPaths) }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Откроется Терминал с командой mo clean. Mole спросит пароль администратора через sudo: вводите его сами, приложение пароль не видит и не хранит. Снятые здесь галочки и защищённые папки будут учтены. Нажмите Пробел в Терминале, если хотите пропустить системную часть.")
        }
    }

    var subtitle: String {
        switch model.phase {
        case .preview: return "Предпросмотр. Снимите галочки с того, что хотите оставить."
        case .done: return "Готово"
        default: return "Сначала список, удаление только после вашего подтверждения"
        }
    }


    // MARK: Idle

    var idle: some View {
        ScrollView {
            HStack(alignment: .top, spacing: Theme.gap) {
                LastCheckCard()
                VStack(spacing: 12) {
                    startCard
                    ProtectedCard()
                    ScheduleCard()
                }
                .frame(width: 300)
            }
        }
    }

    var startCard: some View {
        Card(padding: 20) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Можно освободить").foregroundStyle(Theme.secondary)
                Text(model.lastSummary.map { Fmt.bytes($0.bytes) } ?? "—")
                    .font(.system(size: 30, weight: .bold)).monospacedDigit().foregroundStyle(Theme.strong)
                Text(model.lastSummary == nil ? "Ещё не проверяли" : "по прошлой проверке")
                    .font(.system(size: 12)).foregroundStyle(Theme.tertiary)
                Button { model.startScan() } label: { Text("Найти мусор").frame(maxWidth: .infinity) }
                    .buttonStyle(PillButtonStyle(tint: Screen.clean.tint, prominent: true, large: true))
                    .padding(.top, 4)
                Text("Около минуты, только просмотр. Удалить можно будет после выбора, и перед удалением Mole ещё раз сверит список.")
                    .font(.system(size: 12)).foregroundStyle(Theme.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Running

    func running(title: String, note: String) -> some View {
        VStack(spacing: 18) {
            Spacer()
            ZStack {
                Ring(fraction: model.progress, tint: Screen.clean.tint, lineWidth: 12).frame(width: 150, height: 150)
                    .animation(reduceMotion ? nil : .easeInOut, value: model.progress)
                VStack(spacing: 2) {
                    Text("\(Int(model.progress * 100)) %").font(.system(size: 30, weight: .bold, design: .rounded))
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Text(Fmt.time(Date().timeIntervalSince(model.startedAt))).font(.caption).foregroundStyle(Theme.text.opacity(0.6))
                    }
                }
            }
            Text(loc: title).font(.title3.weight(.semibold))
            Text(loc: note).foregroundStyle(Theme.text.opacity(0.65))
            Card(padding: 12) {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(model.progressLines.suffix(80).enumerated()), id: \.offset) { i, line in
                                Text(CleanModel.russianLine(line)).font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(Theme.text.opacity(line.hasPrefix("➤") ? 0.95 : 0.7))
                                    .lineLimit(1).id(i)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .onChange(of: model.progressLines.count) { proxy.scrollTo(min(model.progressLines.count, 80) - 1) }
                }
            }
            .frame(maxWidth: 640, maxHeight: 150)
            Button("Остановить") { model.cancel() }.buttonStyle(PillButtonStyle())
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Preview

    var preview: some View {
        VStack(spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                categoryList.frame(width: 372)
                if let scan = model.scan, let id = model.selectedCategory,
                   let cat = scan.categories.first(where: { $0.id == id }) {
                    CategoryDetail(category: cat)
                } else {
                    Card { Text("Выберите категорию слева").foregroundStyle(Theme.text.opacity(0.6)) }
                }
            }
            bottomBar
        }
    }

    var categoryList: some View {
        ScrollView {
            VStack(spacing: 6) {
                ForEach(model.scan?.categories.filter { $0.hasWork && !$0.isHintOnly } ?? []) { cat in
                    CategoryRow(category: cat, selected: model.selectedCategory == cat.id)
                        .onTapGesture { model.selectedCategory = cat.id }
                }
                if let scan = model.scan {
                    if !scan.hints.isEmpty { HintsCard(hints: scan.hints) }
                    let empty = scan.categories.filter { !$0.hasWork && !$0.isHintOnly }
                    if !empty.isEmpty {
                        Text("Нечего чистить: " + empty.map(\.info.title).joined(separator: ", "))
                            .font(.caption).foregroundStyle(Theme.text.opacity(0.5)).padding(.top, 4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    SystemCacheCard(systemIncluded: scan.systemIncluded) { systemConfirm = true }
                }
            }
        }
    }

    var bottomBar: some View {
        Card(padding: 14) {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Выбрано \(Fmt.bytes(model.selectedBytes)) из \(Fmt.bytes(model.totalBytes))")
                        .font(.system(size: 18, weight: .bold)).monospacedDigit()
                    HStack(spacing: 6) {
                        Text(Fmt.items(model.selectedCount))
                        if let scan = model.scan {
                            Text("· проверено \(scan.date.formatted(date: .omitted, time: .shortened))")
                            if !scan.deferred.isEmpty {
                                Text("· пропущено, пока открыто: \(scan.deferred.joined(separator: ", "))")
                            }
                        }
                    }
                    .font(.caption).foregroundStyle(Theme.tertiary)
                    Text("Перед удалением Mole ещё раз сверит список. Если появится что-то лишнее, очистка остановится.")
                        .font(.caption).foregroundStyle(Theme.tertiary)
                }
                Spacer()
                Button("Снять все") { model.selectAll(false) }.buttonStyle(PillButtonStyle())
                Button("Выбрать все") { model.selectAll(true) }.buttonStyle(PillButtonStyle())
                Button("Проверить заново") { model.startScan() }.buttonStyle(PillButtonStyle())
                if model.isFresh {
                    Button("Очистить…") { model.showConfirm = true }
                        .buttonStyle(PillButtonStyle(tint: Screen.clean.tint, prominent: true))
                        .disabled(model.selectedCount == 0)
                } else {
                    Text("Список устарел").font(.caption).foregroundStyle(Theme.warning)
                }
            }
        }
    }

    // MARK: Done / failed

    var done: some View {
        let r = model.result
        return ScrollView {
            VStack(spacing: 16) {
                Image(systemName: r?.cancelled == true ? "pause.circle.fill" : "checkmark.circle.fill")
                    .font(.system(size: 64)).foregroundStyle(Screen.clean.tint).padding(.top, 10)
                Text(r?.cancelled == true ? "Очистка остановлена" : "Очистка завершена")
                    .font(.title.weight(.bold))
                if let r {
                    HStack(spacing: 12) {
                        StatTile(title: "Удалено", value: r.removedText.flatMap { Fmt.parseMoleSize($0) }.map { Fmt.bytes($0) } ?? (r.removedText ?? "—"),
                                 caption: r.itemsText.map { RU.detail($0) } ?? "", symbol: "trash", tint: Screen.clean.tint)
                        StatTile(title: "Свободно было", value: Fmt.bytes(r.freeBefore), symbol: "internaldrive", tint: nil)
                        StatTile(title: "Свободно стало", value: Fmt.bytes(r.freeAfter),
                                 caption: "Разница: \(Fmt.bytes(r.freeAfter - r.freeBefore))", symbol: "internaldrive.fill", tint: Screen.clean.tint)
                        StatTile(title: "Время", value: Fmt.time(r.duration), symbol: "clock", tint: nil)
                    }
                    if !r.issues.isEmpty || !r.deferred.isEmpty {
                        Card {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Пропущено или не удалось").font(.headline)
                                ForEach(r.deferred + r.issues, id: \.self) { Text("• " + RU.detail($0)).font(.callout).foregroundStyle(Theme.text.opacity(0.75)) }
                            }
                        }
                    }
                    DisclosureGroup("Подробный журнал Mole") {
                        Text(r.log.joined(separator: "\n")).font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(12).background(RoundedRectangle(cornerRadius: 12).fill(Theme.hover))
                }
                Button("Готово") { model.reset() }.buttonStyle(PillButtonStyle(tint: Screen.clean.tint, prominent: true))
            }
            .frame(maxWidth: 860)
            .frame(maxWidth: .infinity)
        }
    }

    func failed(_ message: String) -> some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 48)).foregroundStyle(Theme.warning)
            Text("Не получилось").font(.title2.bold())
            Text(message).foregroundStyle(Theme.text.opacity(0.75)).multilineTextAlignment(.center).frame(maxWidth: 560)
            Button("Назад") { model.reset() }.buttonStyle(PillButtonStyle())
            Spacer()
        }.frame(maxWidth: .infinity)
    }
}

struct ProtectedNote: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock.shield").foregroundStyle(Screen.clean.tint)
            Text("Всегда защищены: " + Protection.folders.map(\.title).joined(separator: ", "))
                .font(.caption).foregroundStyle(Theme.secondary)
        }
        .help(Protection.folders.map { Fmt.shortPath($0.path) }.joined(separator: "\n"))
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Theme.raised))
    }
}

/// What the last preview found, by section, before a new scan (the Cleanup start screen).
struct LastCheckCard: View {
    @EnvironmentObject var model: CleanModel
    var body: some View {
        let parts = model.lastParts
        let top = parts.first?.bytes ?? 1
        Card(padding: 8) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    if let last = model.lastSummary {
                        Text("Найдено \(Fmt.bytes(last.bytes)) в \(Fmt.plural(parts.count, "месте", "местах", "местах"))")
                            .font(.system(size: 15, weight: .semibold))
                        Text("прошлая проверка: \(last.date.formatted(date: .abbreviated, time: .shortened))")
                            .font(.system(size: 13)).foregroundStyle(Theme.tertiary)
                    } else {
                        Text("Mole ещё не проверял этот Mac").font(.system(size: 15, weight: .semibold))
                        Text("Нажмите «Найти мусор»: появится список кэшей, журналов и остатков программ, ничего не удалится.")
                            .font(.system(size: 13)).foregroundStyle(Theme.secondary)
                    }
                }
                .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 10)
                ForEach(parts, id: \.name) { part in
                    let info = RU.section(part.name)
                    HStack(spacing: 14) {
                        Image(systemName: info.symbol).font(.system(size: 14)).foregroundStyle(Theme.tertiary).frame(width: 20)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(loc: info.title).font(.system(size: 13, weight: .medium))
                            if !info.note.isEmpty {
                                Text(loc: info.note).font(.system(size: 12)).foregroundStyle(Theme.tertiary).lineLimit(1)
                            }
                        }
                        .help(Text(loc: info.note))
                        Spacer(minLength: 12)
                        Bar(fraction: Double(part.bytes) / Double(max(top, 1)), tint: Screen.clean.tint, height: 4).frame(width: 110)
                        Text(Fmt.bytes(part.bytes)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                            .frame(width: 76, alignment: .trailing)
                    }
                    .padding(.horizontal, 12).frame(minHeight: 52)
                    .overlay(alignment: .top) { Theme.line.frame(height: 1) }
                }
            }
        }
    }
}

struct ProtectedCard: View {
    @EnvironmentObject var app: AppState
    var body: some View {
        Card(padding: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Label("Всегда защищены", systemImage: "lock.shield").font(.system(size: 13, weight: .semibold))
                    .labelStyle(TileLabelStyle(tint: Screen.clean.tint))
                Text(Protection.folders.map(\.title).joined(separator: ", "))
                    .font(.system(size: 13)).foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(Protection.folders.map { Fmt.shortPath($0.path) }.joined(separator: "\n"))
                Button("Белый список") { app.screen = .whitelist }
                    .buttonStyle(.plain).font(.system(size: 13, weight: .medium)).foregroundStyle(Screen.clean.tint)
            }
        }
    }
}

/// Automatic cleanup preview: Mole looks for junk on schedule and only notifies.
struct ScheduleCard: View {
    @EnvironmentObject var watchers: Watchers
    @EnvironmentObject var clean: CleanModel
    var body: some View {
        Card(padding: 16) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Проверять сам").font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Picker("", selection: $watchers.scheduleDays) {
                        Text("выкл").tag(0); Text("каждый день").tag(1); Text("раз в 3 дня").tag(3)
                        Text("раз в неделю").tag(7); Text("раз в 2 недели").tag(14)
                    }
                    .labelsHidden().fixedSize()
                }
                Text("Только от сети. Mole ищет мусор и присылает уведомление; удаляете вы сами.")
                    .font(.system(size: 12)).foregroundStyle(Theme.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                if let last = watchers.lastScan {
                    Text("последняя: \(last.formatted(date: .abbreviated, time: .shortened)) — \(watchers.lastScanResult ?? "")")
                        .font(.system(size: 12)).foregroundStyle(Theme.tertiary)
                }
                HStack(spacing: 6) {
                    Toggle("Обновлять список в фоне", isOn: $watchers.quietPreview)
                        .toggleStyle(.checkbox).font(.system(size: 13)).foregroundStyle(Theme.secondary)
                        .help("Раз в 3 часа, только от сети и без уведомлений: «Обзор» и «Очистка» открываются со свежими цифрами. Ничего не удаляет.")
                    if clean.quietScanning { ProgressView().controlSize(.mini) }
                }
            }
        }
    }
}

struct CategoryRow: View {
    @EnvironmentObject var model: CleanModel
    let category: CleanCategory
    let selected: Bool
    var body: some View {
        HStack(spacing: 10) {
            CheckBox(state: model.state(category)) { model.toggle(category) }
            Image(systemName: category.info.symbol).font(.system(size: 14)).foregroundStyle(Theme.tertiary).frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(loc: category.info.title).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(category.groups.count) \(Fmt.plural(category.groups.count, "источник", "источника", "источников").split(separator: " ").last ?? "")")
                    .font(.caption).foregroundStyle(Theme.tertiary)
            }
            Spacer()
            Text(Fmt.bytes(model.bytes(category, selectedOnly: true)))
                .font(.system(size: 13, weight: .semibold)).monospacedDigit()
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(selected ? Theme.raised : Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(selected ? Color.clear : Theme.cardBorder))
        .contentShape(Rectangle())
    }
}

struct HintsCard: View {
    let hints: [MoleRow]
    var body: some View {
        Card(padding: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Label("Крупное, но Mole это не удаляет", systemImage: "lightbulb.fill")
                    .font(.caption.weight(.semibold)).foregroundStyle(Theme.warning)
                ForEach(hints) { h in
                    let parts = h.detail.components(separatedBy: " · ")
                    let path = parts.last ?? ""
                    let full = path.replacingOccurrences(of: "~", with: NSHomeDirectory())
                    let keep = Protection.title(for: full)
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 4) {
                                Text(RU.label(h.label)).font(.callout)
                                if keep != nil { Image(systemName: "lock.fill").font(.caption2).foregroundStyle(Theme.warning) }
                            }
                            Text(keep != nil ? "нужно для работы, защищено" : path)
                                .font(.caption2).foregroundStyle(Theme.text.opacity(0.5)).lineLimit(1)
                        }
                        Spacer()
                        Text(parts.first.flatMap { Fmt.parseMoleSize($0) }.map { Fmt.bytes($0) } ?? "").font(.callout.monospacedDigit())
                        Button { revealInFinder(path.replacingOccurrences(of: "~", with: NSHomeDirectory())) } label: {
                            Image(systemName: "magnifyingglass")
                        }.buttonStyle(.plain).help("Показать в Finder")
                    }
                }
            }
        }
    }
}

struct SystemCacheCard: View {
    let systemIncluded: Bool
    let open: () -> Void
    var body: some View {
        Card(padding: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Label("Системные кэши", systemImage: "lock.fill").font(.caption.weight(.semibold)).foregroundStyle(Theme.text.opacity(0.85))
                Text(systemIncluded
                     ? "Включены в этот предпросмотр."
                     : "Не входят в предпросмотр: Mole нужен пароль администратора. Пароль вводится только в Терминале, приложение его не видит.")
                    .font(.caption).foregroundStyle(Theme.text.opacity(0.6))
                TimelineView(.periodic(from: .now, by: 3)) { _ in
                    VStack(alignment: .leading, spacing: 6) {
                        Button("Предпросмотр в Терминале") { TerminalLauncher.systemPreview() }.buttonStyle(PillButtonStyle())
                        Button("Очистить в Терминале…", action: open).buttonStyle(PillButtonStyle())
                            .disabled(!TerminalLauncher.systemPreviewRecently)
                            .opacity(TerminalLauncher.systemPreviewRecently ? 1 : 0.4)
                            .help("Сначала откройте предпросмотр в Терминале")
                    }
                }
            }
        }
    }
}

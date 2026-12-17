import SwiftUI

struct OptimizeView: View {
    @EnvironmentObject var model: OptimizeModel
    @UIState private var confirmOptimize = false
    @UIState private var killTarget: ProcessInfoRow?
    @UIState private var trashTarget: LaunchItem?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ScreenHeader(screen: .optimize, subtitle: "Почему занята память и что её освободит, тяжёлые процессы, автозапуск и обслуживание macOS")
                if let m = model.message {
                    Banner(m)
                }
                MemoryOverviewCard()
                HStack(alignment: .top, spacing: 14) {
                    MemoryConsumersCard()
                    MemoryAdviceCard().frame(width: 400)
                }
                HStack(alignment: .top, spacing: 14) {
                    heavyCard
                    maintenanceCard
                }
                launchCard
            }
            .padding(24)
        }
        .overlay { if model.freeShown { FreeMemoryPanel() } }
        .onAppear { model.refreshAll() }
        .alert("Выполнить обслуживание Mole?", isPresented: $confirmOptimize) {
            Button("Открыть Терминал") { TerminalLauncher.optimize() }
            Button("Отмена", role: .cancel) {}
        } message: { Text("Откроется Терминал с командой mo optimize. Часть задач требует пароль администратора: его спросит sudo в Терминале, приложение пароль не видит.") }
        .alert("Завершить процесс «\(killTarget?.name ?? "")»?", isPresented: Binding(get: { killTarget != nil }, set: { if !$0 { killTarget = nil } })) {
            Button("Завершить", role: .destructive) { if let p = killTarget { model.kill(p) }; killTarget = nil }
            Button("Отмена", role: .cancel) { killTarget = nil }
        } message: { Text("Процессу будет отправлен сигнал завершения (как «Завершить» в Мониторинге системы).") }
        .alert("Убрать «\(trashTarget?.label ?? "")» из автозапуска?", isPresented: Binding(get: { trashTarget != nil }, set: { if !$0 { trashTarget = nil } })) {
            Button("В Корзину", role: .destructive) { if let t = trashTarget { model.trashLaunchAgent(t) }; trashTarget = nil }
            Button("Отмена", role: .cancel) { trashTarget = nil }
        } message: { Text("Агент будет остановлен, а его файл перемещён в Корзину. Вернуть можно из Корзины.") }
    }

    // MARK: Heavy processes

    var heavyCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Тяжёлые процессы", systemImage: "flame").font(.headline).labelStyle(TileLabelStyle(tint: Screen.optimize.tint))
                    Spacer()
                    Button { model.refreshHeavy() } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel(Text("Обновить")).buttonStyle(.plain)
                }
                HStack { Text("Процесс"); Spacer(); Text("ЦП").frame(width: 56, alignment: .trailing); Text("Память").frame(width: 76, alignment: .trailing); Spacer().frame(width: 28) }
                    .font(.caption.weight(.semibold)).foregroundStyle(Theme.tertiary)
                ForEach(model.heavy) { p in
                    HStack {
                        Image(nsImage: AppIcons.icon(pid: p.pid)).resizable().frame(width: 16, height: 16)
                        Text(p.name).lineLimit(1)
                        Spacer()
                        Text(Fmt.number(p.cpu, digits: 1) + "\u{202F}%").frame(width: 56, alignment: .trailing).monospacedDigit()
                        Text(Fmt.bytes(Int64(p.memory))).frame(width: 76, alignment: .trailing).monospacedDigit()
                        Button { killTarget = p } label: { Image(systemName: "xmark.circle.fill") }.accessibilityLabel(Text("Завершить процесс"))
                            .buttonStyle(.plain).foregroundStyle(model.canKill(p) ? Theme.danger : Theme.controlBorder)
                            .disabled(!model.canKill(p)).frame(width: 28)
                            .help(model.canKill(p) ? "Завершить процесс" : "Системный или защищённый процесс")
                    }
                    .font(.callout)
                }
            }
        }
    }

    // MARK: Mole optimize

    var maintenanceCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Обслуживание macOS (mo optimize)", systemImage: "wrench.and.screwdriver").font(.headline).labelStyle(TileLabelStyle(tint: Screen.optimize.tint))
                    Spacer()
                    Button { model.loadOptimizePreview() } label: { Image(systemName: "arrow.clockwise") }.accessibilityLabel(Text("Обновить")).buttonStyle(.plain)
                }
                if model.tasksLoading { Spinner(label: "Mole проверяет систему (без изменений)…") }
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(model.tasks) { t in
                            VStack(alignment: .leading, spacing: 1) {
                                Label(t.title, systemImage: t.warning ? "exclamationmark.triangle.fill" : "checkmark.circle")
                                    .font(.callout.weight(.medium)).foregroundStyle(t.warning ? Theme.warning : Theme.strong)
                                ForEach(t.lines, id: \.self) { Text($0).font(.caption).foregroundStyle(Theme.secondary) }
                            }
                        }
                    }
                }
                .frame(height: 250)
                HStack {
                    Button("Выполнить в Терминале…") { confirmOptimize = true }
                        .buttonStyle(PillButtonStyle(tint: Screen.optimize.tint, prominent: true))
                    Button("Объекты входа") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!)
                    }
                    .buttonStyle(PillButtonStyle())
                }
            }
        }
    }

    // MARK: Autostart

    var launchCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Автозапуск: агенты и службы", systemImage: "bolt.horizontal.circle").font(.headline).labelStyle(TileLabelStyle(tint: Screen.optimize.tint))
                    Spacer()
                    Text("Проверьте незнакомые и без подписи").font(.caption).foregroundStyle(Theme.secondary)
                }
                ForEach(model.launchItems) { item in
                    HStack(spacing: 10) {
                        Image(systemName: item.signer == "без подписи" || !item.programExists ? "exclamationmark.shield.fill" : "checkmark.shield")
                            .foregroundStyle(item.signer == "без подписи" || !item.programExists ? Theme.warning : Theme.ok)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.label).font(.system(size: 13, weight: .medium)).lineLimit(1)
                            Text("\(item.scope) · \(item.programExists ? item.signer : "программа не найдена") · \(item.program.map { Fmt.shortPath($0) } ?? "—")")
                                .font(.caption).foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        Button { revealInFinder(item.path) } label: { Image(systemName: "magnifyingglass") }.accessibilityLabel(Text("Показать в Finder")).buttonStyle(.plain).help("Показать в Finder")
                        if item.userOwned {
                            Button { trashTarget = item } label: { Image(systemName: "trash") }.accessibilityLabel(Text("Убрать из автозапуска")).buttonStyle(.plain).help("Убрать из автозапуска")
                        }
                    }
                    .padding(.vertical, 2)
                }
                if model.launchItems.isEmpty { Text("Нет агентов автозапуска").foregroundStyle(Theme.secondary) }
                Text("Системные службы (root) убираются только с паролем администратора: откройте файл в Finder и удалите его там.")
                    .font(.caption).foregroundStyle(Theme.tertiary)
            }
        }
    }
}

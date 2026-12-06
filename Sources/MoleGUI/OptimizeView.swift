import SwiftUI

struct OptimizeView: View {
    @EnvironmentObject var model: OptimizeModel
    @UIState private var confirmForce = false
    @UIState private var confirmOptimize = false
    @UIState private var killTarget: ProcessInfoRow?
    @UIState private var trashTarget: LaunchItem?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ScreenHeader(screen: .optimize, subtitle: "Память, запущенные программы, тяжёлые процессы, автозапуск и обслуживание macOS")
                if let m = model.message {
                    Label(m, systemImage: "info.circle.fill").padding(10)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.1)))
                }
                HStack(alignment: .top, spacing: 14) {
                    memoryCard.frame(width: 330)
                    appsCard
                }
                HStack(alignment: .top, spacing: 14) {
                    heavyCard
                    maintenanceCard
                }
                launchCard
            }
            .padding(24)
        }
        .onAppear { model.refreshAll() }
        .alert("Завершить принудительно?", isPresented: $confirmForce) {
            Button("Завершить", role: .destructive) { model.quit(model.selected, force: true) }
            Button("Отмена", role: .cancel) {}
        } message: { Text("Несохранённые документы в выбранных программах пропадут.") }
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

    // MARK: Memory

    var memoryCard: some View {
        let m = model.memory
        let t = Double(max(m.total, 1))
        return Card {
            VStack(alignment: .leading, spacing: 12) {
                Label("Оперативная память", systemImage: "memorychip").font(.headline).foregroundStyle(Screen.optimize.tint)
                HStack(spacing: 16) {
                    RingGauge(segments: [(Double(m.app) / t, PopupColor.blue), (Double(m.wired) / t, PopupColor.orange),
                                         (Double(m.compressed) / t, PopupColor.pink)], center: "\(Int(m.usedPercent))%", size: 92, lineWidth: 10)
                    VStack(alignment: .leading, spacing: 5) {
                        DetailRow(color: PopupColor.blue, title: "Программы", value: Fmt.bytes(Int64(m.app)))
                        DetailRow(color: PopupColor.orange, title: "Системная", value: Fmt.bytes(Int64(m.wired)))
                        DetailRow(color: PopupColor.pink, title: "Сжатая", value: Fmt.bytes(Int64(m.compressed)))
                        DetailRow(color: PopupColor.track, title: "Кэш файлов", value: Fmt.bytes(Int64(m.cached)))
                    }
                    .font(.callout)
                }
                Button {
                    model.purge()
                } label: {
                    Label(model.purging ? "Освобождаю…" : "Освободить память", systemImage: "wind")
                }
                .buttonStyle(PillButtonStyle(tint: Screen.optimize.tint, prominent: true))
                .disabled(model.purging)
                Text("Сбрасывает кэш файлов в памяти (purge). Нужен пароль администратора: его спросит сама macOS в своём окне. Больше всего памяти освобождает закрытие тяжёлых программ.")
                    .font(.caption).foregroundStyle(.white.opacity(0.6))
            }
        }
    }

    // MARK: Apps

    var appsCard: some View {
        Card(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Label("Запущенные программы", systemImage: "app.badge.checkmark").font(.headline).foregroundStyle(Screen.optimize.tint)
                    Spacer()
                    Text("\(model.apps.count) · \(Fmt.bytes(Int64(model.apps.reduce(0) { $0 + $1.memory })))").foregroundStyle(.white.opacity(0.6))
                    Button { model.refreshApps() } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.plain)
                }
                .padding(14)
                Divider().overlay(Color.white.opacity(0.1))
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(model.apps) { app in appRow(app) }
                    }
                    .padding(6)
                }
                .frame(height: 230)
                Divider().overlay(Color.white.opacity(0.1))
                HStack {
                    Text(model.selected.isEmpty ? "Отметьте программы, чтобы закрыть их" : "Выбрано: \(model.selected.count)")
                        .font(.caption).foregroundStyle(.white.opacity(0.6))
                    Spacer()
                    Button("Завершить") { model.quit(model.selected, force: false) }
                        .buttonStyle(PillButtonStyle(tint: Screen.optimize.tint, prominent: true)).disabled(model.selected.isEmpty)
                    Button("Принудительно…") { confirmForce = true }.buttonStyle(PillButtonStyle()).disabled(model.selected.isEmpty)
                }
                .padding(12)
            }
        }
    }

    func appRow(_ app: RunningApp) -> some View {
        let on = model.selected.contains(app.pid)
        return HStack(spacing: 10) {
            CheckBox(state: on ? .on : .off, tint: Screen.optimize.tint, disabled: app.protectedReason != nil) {
                if on { model.selected.remove(app.pid) } else { model.selected.insert(app.pid) }
            }
            Image(nsImage: app.bundlePath.map { NSWorkspace.shared.icon(forFile: $0) } ?? NSImage()).resizable().frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 0) {
                Text(app.name).font(.system(size: 13, weight: .medium))
                if let r = app.protectedReason { Text("защищено: \(r)").font(.caption2).foregroundStyle(.yellow) }
            }
            Spacer()
            Text(Fmt.bytes(Int64(app.memory))).font(.system(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
    }

    // MARK: Heavy processes

    var heavyCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("Тяжёлые процессы", systemImage: "flame").font(.headline).foregroundStyle(Screen.optimize.tint)
                    Spacer()
                    Button { model.refreshHeavy() } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.plain)
                }
                HStack { Text("Процесс"); Spacer(); Text("ЦП").frame(width: 56, alignment: .trailing); Text("Память").frame(width: 76, alignment: .trailing); Spacer().frame(width: 28) }
                    .font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.5))
                ForEach(model.heavy) { p in
                    HStack {
                        Image(nsImage: AppIcons.icon(pid: p.pid)).resizable().frame(width: 16, height: 16)
                        Text(p.name).lineLimit(1)
                        Spacer()
                        Text(Fmt.number(p.cpu, digits: 1) + "%").frame(width: 56, alignment: .trailing).monospacedDigit()
                        Text(Fmt.bytes(Int64(p.memory))).frame(width: 76, alignment: .trailing).monospacedDigit()
                        Button { killTarget = p } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).foregroundStyle(model.canKill(p) ? Color(hex: 0xFF6B6B) : .white.opacity(0.15))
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
                    Label("Обслуживание macOS (mo optimize)", systemImage: "wrench.and.screwdriver").font(.headline).foregroundStyle(Screen.optimize.tint)
                    Spacer()
                    Button { model.loadOptimizePreview() } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.plain)
                }
                if model.tasksLoading { Spinner(label: "Mole проверяет систему (без изменений)…") }
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(model.tasks) { t in
                            VStack(alignment: .leading, spacing: 1) {
                                Label(t.title, systemImage: t.warning ? "exclamationmark.triangle.fill" : "checkmark.circle")
                                    .font(.callout.weight(.medium)).foregroundStyle(t.warning ? .yellow : .white)
                                ForEach(t.lines, id: \.self) { Text($0).font(.caption).foregroundStyle(.white.opacity(0.55)) }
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
                    Label("Автозапуск: агенты и службы", systemImage: "bolt.horizontal.circle").font(.headline).foregroundStyle(Screen.optimize.tint)
                    Spacer()
                    Text("Проверьте незнакомые и без подписи").font(.caption).foregroundStyle(.white.opacity(0.55))
                }
                ForEach(model.launchItems) { item in
                    HStack(spacing: 10) {
                        Image(systemName: item.signer == "без подписи" || !item.programExists ? "exclamationmark.shield.fill" : "checkmark.shield")
                            .foregroundStyle(item.signer == "без подписи" || !item.programExists ? .orange : .green)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.label).font(.system(size: 13, weight: .medium)).lineLimit(1)
                            Text("\(item.scope) · \(item.programExists ? item.signer : "программа не найдена") · \(item.program.map { Fmt.shortPath($0) } ?? "—")")
                                .font(.caption).foregroundStyle(.white.opacity(0.55)).lineLimit(1).truncationMode(.middle)
                        }
                        Spacer()
                        Button { revealInFinder(item.path) } label: { Image(systemName: "magnifyingglass") }.buttonStyle(.plain).help("Показать в Finder")
                        if item.userOwned {
                            Button { trashTarget = item } label: { Image(systemName: "trash") }.buttonStyle(.plain).help("Убрать из автозапуска")
                        }
                    }
                    .padding(.vertical, 2)
                }
                if model.launchItems.isEmpty { Text("Нет агентов автозапуска").foregroundStyle(.white.opacity(0.6)) }
                Text("Системные службы (root) убираются только с паролем администратора: откройте файл в Finder и удалите его там.")
                    .font(.caption).foregroundStyle(.white.opacity(0.5))
            }
        }
    }
}

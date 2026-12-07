import SwiftUI

/// Tabs of the «Очистка» screen other than caches: project build folders, installers, Intel code, Mole's history.
struct MoleToolsView: View {
    @EnvironmentObject var tools: MoleToolsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let m = tools.message {
                Label(m, systemImage: "info.circle.fill").padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.1)))
            }
            switch tools.tab {
            case .projects: ProjectsTab()
            case .installers: InstallersTab()
            case .slim: SlimTab()
            case .history: HistoryTab()
            case .caches: EmptyView()
            }
        }
    }
}

/// Header of a tool card: title, explanation, actions.
struct ToolHeader<Actions: View>: View {
    let title: String
    let note: String
    @ViewBuilder var actions: Actions
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(loc: title).font(.headline)
                Text(loc: note).font(.caption).foregroundStyle(.white.opacity(0.6)).lineLimit(4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) { actions }.fixedSize()
        }
        .padding(14)
    }
}

struct ToolRowView: View {
    let row: ToolRow
    var check: CheckState?
    var onToggle: () -> Void = {}
    var locked = false
    var body: some View {
        HStack(spacing: 10) {
            if let check {
                CheckBox(state: locked ? .off : check, tint: Screen.clean.tint, disabled: locked) { onToggle() }
            }
            if !row.path.isEmpty {
                Image(nsImage: NSWorkspace.shared.icon(forFile: row.path)).resizable().frame(width: 22, height: 22)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(row.title).font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
                Text(locked ? "защищено белым списком" : row.detail).font(.caption).foregroundStyle(.white.opacity(0.55))
            }
            Spacer()
            Text(Fmt.bytes(row.size)).font(.callout.monospacedDigit())
            if !row.path.isEmpty {
                Button { revealInFinder(row.path) } label: { Image(systemName: "magnifyingglass").font(.caption) }
                    .buttonStyle(.plain).help("Показать в Finder")
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 5)
    }
}

struct ProjectsTab: View {
    @EnvironmentObject var tools: MoleToolsModel
    @UIState private var confirm = false

    var body: some View {
        let chosen = tools.projectsChosen
        let bytes = chosen.reduce(0) { $0 + $1.size }
        Card(padding: 0, stretch: true) {
            VStack(alignment: .leading, spacing: 0) {
                ToolHeader(title: "Папки сборки старых проектов",
                           note: "mo purge: node_modules, build, target, .gradle и т. п. в проектах, которые не менялись больше 7 дней. Они создаются заново при следующей сборке. Удаляются насовсем, не в Корзину.") {
                    Button(tools.projects.isEmpty ? "Найти" : "Найти заново") { tools.scanProjects() }
                        .buttonStyle(PillButtonStyle(tint: Screen.clean.tint, prominent: tools.projects.isEmpty)).disabled(tools.loading != nil)
                    Button("Удалить \(Fmt.bytes(bytes))…") { confirm = true }
                        .buttonStyle(PillButtonStyle(tint: Color(hex: 0xFF6B6B), prominent: true))
                        .disabled(chosen.isEmpty || tools.loading != nil || !tools.projectsFresh)
                }
                Divider().overlay(Color.white.opacity(0.1))
                if tools.loading == .projects { Spinner(label: "Mole ищет папки сборки…").padding(14) }
                if tools.projectsDate != nil && !tools.projectsFresh {
                    Text("Предпросмотр старше 20 минут — найдите заново перед удалением.").font(.caption).foregroundStyle(.yellow).padding(14)
                }
                if tools.projectsDate != nil && tools.projects.isEmpty && tools.loading == nil {
                    Text("Старых папок сборки не найдено.").foregroundStyle(.white.opacity(0.6)).padding(14)
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(tools.projects) { r in
                            let locked = Protection.isProtected(r.path)
                            ToolRowView(row: r, check: tools.projectsOff.contains(r.path) ? .off : .on, onToggle: {
                                if tools.projectsOff.contains(r.path) { tools.projectsOff.remove(r.path) } else { tools.projectsOff.insert(r.path) }
                            }, locked: locked)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
        }
        .onAppear { if tools.projectsDate == nil { tools.scanProjects() } }
        .alert("Удалить папки сборки?", isPresented: $confirm) {
            Button("Удалить \(chosen.count)", role: .destructive) { tools.purgeChosen() }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("\(Fmt.items(chosen.count)), \(Fmt.bytes(bytes)). Папки удаляются насовсем; при следующей сборке проекта они появятся снова. Перед удалением Mole ещё раз проверит список, и если он изменился, ничего не удалит.")
        }
    }
}

struct InstallersTab: View {
    @EnvironmentObject var tools: MoleToolsModel
    @UIState private var confirm = false

    var body: some View {
        let chosen = tools.installers.filter { tools.installersOn.contains($0.path) }
        let bytes = chosen.reduce(0) { $0 + $1.size }
        Card(padding: 0, stretch: true) {
            VStack(alignment: .leading, spacing: 0) {
                ToolHeader(title: "Установщики и образы дисков",
                           note: "mo installer: .dmg, .pkg, .iso, .xip и архивы с программами в «Загрузках», на рабочем столе, в «Документах» и в кэше Homebrew. После установки они не нужны. Отмеченные уходят в Корзину.") {
                    Button("Найти заново") { tools.scanInstallers() }
                        .buttonStyle(PillButtonStyle(tint: Screen.clean.tint)).disabled(tools.loading != nil)
                    Button("В Корзину \(Fmt.bytes(bytes))…") { confirm = true }
                        .buttonStyle(PillButtonStyle(tint: Color(hex: 0xFF6B6B), prominent: true)).disabled(chosen.isEmpty)
                }
                Divider().overlay(Color.white.opacity(0.1))
                if tools.loading == .installers { Spinner(label: "Mole ищет установщики…").padding(14) }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(tools.installers) { r in
                            let on = tools.installersOn.contains(r.path)
                            ToolRowView(row: r, check: on ? .on : .off, onToggle: {
                                if on { tools.installersOn.remove(r.path) } else { tools.installersOn.insert(r.path) }
                            }, locked: r.path.isEmpty)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
        }
        .onAppear { if tools.installers.isEmpty { tools.scanInstallers() } }
        .alert("Переместить установщики в Корзину?", isPresented: $confirm) {
            Button("В Корзину", role: .destructive) { tools.trashInstallers() }
            Button("Отмена", role: .cancel) {}
        } message: { Text("\(Fmt.items(chosen.count)), \(Fmt.bytes(bytes)). Их можно вернуть из Корзины.") }
    }
}

struct SlimTab: View {
    @EnvironmentObject var tools: MoleToolsModel

    var body: some View {
        let total = tools.slim.reduce(0) { $0 + $1.size }
        Card(padding: 0, stretch: true) {
            VStack(alignment: .leading, spacing: 0) {
                ToolHeader(title: "Код для Intel в программах",
                           note: "mo slim: универсальные программы содержат копию для Mac на Intel, на Apple Silicon она не нужна. Mole проверяет подпись облегчённой копии, а оригинал кладёт в Корзину. Обновление программы вернёт код обратно. Выбор и подтверждение — в Терминале.") {
                    Button("Найти заново") { tools.scanSlim() }
                        .buttonStyle(PillButtonStyle(tint: Screen.clean.tint)).disabled(tools.loading != nil)
                    Button("Облегчить в Терминале…") { TerminalLauncher.slim() }
                        .buttonStyle(PillButtonStyle(tint: Screen.clean.tint, prominent: true)).disabled(tools.slim.isEmpty)
                }
                Divider().overlay(Color.white.opacity(0.1))
                if tools.loading == .slim { Spinner(label: "Mole проверяет программы…").padding(14) }
                ForEach(tools.slim) { ToolRowView(row: $0) }
                if !tools.slim.isEmpty {
                    Text("Всего можно освободить \(Fmt.bytes(total)). Перед облегчением закройте эти программы.")
                        .font(.caption).foregroundStyle(.white.opacity(0.6)).padding(14)
                }
                Spacer(minLength: 0)
            }
        }
        .onAppear { if tools.slim.isEmpty { tools.scanSlim() } }
    }
}

struct HistoryTab: View {
    @EnvironmentObject var tools: MoleToolsModel

    var body: some View {
        Card(padding: 0, stretch: true) {
            VStack(alignment: .leading, spacing: 0) {
                ToolHeader(title: "Журнал Mole", note: "mo history: последние запуски Mole — из приложения и из Терминала. Что именно удалено, записано в журнал удалений.") {
                    Button("Журнал удалений") { revealInFinder(NSHomeDirectory() + "/Library/Logs/mole/deletions.log") }
                        .buttonStyle(PillButtonStyle(tint: Screen.clean.tint))
                    Button { tools.loadHistory() } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(PillButtonStyle(tint: Screen.clean.tint)).disabled(tools.loading != nil)
                }
                Divider().overlay(Color.white.opacity(0.1))
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(tools.history) { e in
                            HStack(spacing: 12) {
                                Image(systemName: e.command.hasSuffix("dry-run") ? "eye" : "trash")
                                    .foregroundStyle(e.command.hasSuffix("dry-run") ? .white.opacity(0.5) : Screen.clean.tint).frame(width: 18)
                                Text(e.started_at).font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.6)).frame(width: 130, alignment: .leading)
                                Text(MoleToolsModel.commandName(e.command)).font(.system(size: 13))
                                Spacer()
                                if let a = e.actions, a.removed + a.trashed + a.failed > 0 {
                                    Text("удалено \(a.removed + a.trashed)" + (a.failed > 0 ? ", ошибок \(a.failed)" : ""))
                                        .font(.caption).foregroundStyle(a.failed > 0 ? .orange : .white.opacity(0.6))
                                }
                                Text(e.items.map { Fmt.items($0) } ?? "").font(.caption).foregroundStyle(.white.opacity(0.6)).frame(width: 110, alignment: .trailing)
                                Text(e.size.flatMap(Fmt.parseMoleSize).map { Fmt.bytes($0) } ?? "").font(.callout.monospacedDigit()).frame(width: 80, alignment: .trailing)
                            }
                            .padding(.horizontal, 14).padding(.vertical, 5)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
        }
        .onAppear { tools.loadHistory() }
    }
}

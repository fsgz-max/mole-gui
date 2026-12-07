import SwiftUI

/// Pearcleaner-style uninstaller: apps grouped by location on the left, every found file with a checkbox on the right.
struct UninstallView: View {
    @EnvironmentObject var model: UninstallModel
    @UIState private var confirm = false
    @UIState private var confirmOrphans = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                ScreenHeader(screen: .uninstall, subtitle: "Программа и все её файлы уходят в Корзину. Можно только сбросить данные, оставив программу.")
                Picker("", selection: $model.tab) {
                    ForEach(UninstallModel.Tab.allCases) { Text(loc: $0.rawValue).tag($0) }
                }
                .labelsHidden().pickerStyle(.segmented).frame(width: 330)
            }
            if let m = model.message {
                Label(m, systemImage: "info.circle.fill").font(.callout).padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.1)))
            }
            switch model.tab {
            case .apps: appsTab
            case .orphans: orphansTab
            case .updates: BrewUpdatesTab()
            }
        }
        .padding(24)
        .onAppear { if model.apps.isEmpty { model.load() } }
        .onChange(of: model.tab) { if model.tab == .orphans && model.orphans.isEmpty { model.scanOrphans() } }
        .alert(confirmTitle, isPresented: $confirm) {
            Button("В Корзину", role: .destructive) { model.removeChecked() }
            Button("Отмена", role: .cancel) {}
        } message: { Text(confirmText) }
        .alert("Переместить остатки в Корзину?", isPresented: $confirmOrphans) {
            Button("В Корзину", role: .destructive) { model.removeOrphans() }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Выбрано групп: \(model.orphanChecked.count), \(Fmt.bytes(model.orphanCheckedBytes)). Это файлы программ, которых больше нет на Mac. Вернуть их можно из Корзины.")
        }
    }

    var confirmTitle: String {
        guard let a = model.selected else { return "" }
        return model.checked.contains(a.path) ? "Удалить «\(a.name)»?" : "Сбросить «\(a.name)»?"
    }

    var confirmText: String {
        guard let a = model.selected else { return "" }
        var lines = ["В Корзину: \(Fmt.items(model.checked.count)), \(Fmt.bytes(model.checkedBytes)). Вернуть можно из Корзины."]
        if !model.checked.contains(a.path) { lines.append("Сама программа останется, удалятся только её данные и настройки.") }
        if model.isRunning(a) { lines.append("Программа запущена: Mole GUI сначала закроет её.") }
        if model.files.contains(where: { model.checked.contains($0.path) && !FileManager.default.isWritableFile(atPath: ($0.path as NSString).deletingLastPathComponent) }) {
            lines.append("Часть файлов системная: macOS попросит пароль администратора в своём окне.")
        }
        if model.checked.contains(a.path), let token = model.caskToken(a), model.alsoBrew {
            lines.append("Запись Homebrew «\(token)» тоже будет убрана.")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: Apps tab

    var appsTab: some View {
        HStack(alignment: .top, spacing: 14) {
            sidebar.frame(width: 330)
            detail
        }
    }

    var sidebar: some View {
        Card(padding: 0) {
            VStack(spacing: 0) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.5))
                    TextField("Поиск…", text: $model.search).textFieldStyle(.plain)
                    Button { model.load() } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.plain).help("Обновить")
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(Capsule().fill(Color.white.opacity(0.08)))
                .padding(10)
                if model.loading && model.apps.isEmpty { Spinner(label: "Ищу программы…").padding(20) }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        group(.user)
                        group(.system)
                    }
                    .padding(.horizontal, 8).padding(.bottom, 8)
                }
                Text("\(Fmt.plural(model.apps.count, "программа", "программы", "программ")) · \(Fmt.bytes(model.apps.reduce(0) { $0 + (model.sizes[$1.path] ?? 0) }))")
                    .font(.caption).foregroundStyle(.white.opacity(0.5)).padding(8)
            }
        }
    }

    @ViewBuilder func group(_ g: InstalledApp.Group) -> some View {
        let list = model.filtered(g)
        if !list.isEmpty {
            HStack(spacing: 8) {
                Text(g.rawValue).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                Text("\(list.count)").font(.caption.weight(.semibold)).padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Capsule().fill(Color.white.opacity(0.12)))
            }
            .padding(.horizontal, 8).padding(.top, 10).padding(.bottom, 4)
            ForEach(list) { app in sidebarRow(app) }
        }
    }

    func sidebarRow(_ app: InstalledApp) -> some View {
        let sel = model.selected == app
        return HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 4) {
                    Text(app.name).font(.system(size: 13.5, weight: sel ? .semibold : .regular)).lineLimit(1)
                    if model.isProtectedApp(app) { Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.yellow) }
                }
                if model.caskToken(app) != nil { Text("Homebrew").font(.caption2).foregroundStyle(.white.opacity(0.45)) }
            }
            Spacer()
            Text(model.sizes[app.path].map { Fmt.bytes($0) } ?? "…").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).monospacedDigit()
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(sel ? Color.white.opacity(0.16) : .clear))
        .contentShape(Rectangle())
        .onTapGesture { model.selected = app }
    }

    @ViewBuilder var detail: some View {
        if let app = model.selected {
            ZStack(alignment: .bottom) {
                Card(padding: 0, stretch: true) {
                    VStack(alignment: .leading, spacing: 0) {
                        appHeader(app).padding(16)
                        Divider().overlay(Color.white.opacity(0.1))
                        if model.isProtectedApp(app) {
                            Label(app.bundleID == "local.molegui" ? "Это само приложение." : "В Claude работает Claude Code, а его данные защищены: удаление отключено.",
                                  systemImage: "lock.shield.fill").foregroundStyle(.yellow).padding(16)
                        } else if model.scanning {
                            Spinner(label: "Ищу файлы программы…").padding(16)
                        } else {
                            HStack {
                                Text("\(model.checked.count)/\(model.files.count) файлов").foregroundStyle(.white.opacity(0.6))
                                Spacer()
                                if let at = model.scannedAt { Text("Обновлено \(at.formatted(date: .omitted, time: .shortened))").foregroundStyle(.white.opacity(0.5)) }
                            }
                            .font(.callout).padding(.horizontal, 16).padding(.top, 10)
                            ScrollView {
                                LazyVStack(spacing: 0) {
                                    ForEach(model.files) { f in fileRow(f) }
                                }
                                .padding(.bottom, 70)
                            }
                        }
                    }
                }
                if !model.isProtectedApp(app) && !model.files.isEmpty && !model.scanning { bottomBar }
            }
        } else {
            Card(stretch: true) {
                VStack(spacing: 10) {
                    Image(systemName: "hand.point.left.fill").font(.system(size: 36)).foregroundStyle(.white.opacity(0.5))
                    Text("Выберите программу слева").font(.headline)
                    Text("Mole GUI найдёт все её файлы: настройки, кэши, журналы, контейнеры, агенты запуска. Галочками выберите, что удалить.")
                        .font(.callout).foregroundStyle(.white.opacity(0.6)).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    func appHeader(_ app: InstalledApp) -> some View {
        HStack(spacing: 14) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 60, height: 60)
            VStack(alignment: .leading, spacing: 4) {
                Text(app.name).font(.title2.bold())
                Text([app.version.isEmpty ? nil : "Версия \(app.version)", app.bundleID].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.white.opacity(0.55))
                HStack(spacing: 14) {
                    Toggle("Только сбросить, программу оставить", isOn: $model.resetOnly).toggleStyle(.checkbox)
                    if model.caskToken(app) != nil {
                        Toggle("Убрать запись Homebrew", isOn: $model.alsoBrew).toggleStyle(.checkbox)
                    }
                }
                .font(.caption)
                .disabled(model.isProtectedApp(app))
            }
            Spacer()
            Button { revealInFinder(app.path) } label: { Label("В Finder", systemImage: "magnifyingglass") }.buttonStyle(PillButtonStyle())
        }
    }

    func fileRow(_ f: FoundFile) -> some View {
        let on = model.checked.contains(f.path)
        return VStack(spacing: 0) {
            HStack(spacing: 14) {
                Button { model.toggle(f) } label: {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 20))
                        .foregroundStyle(on ? Color(hex: 0x2F8CFF) : .white.opacity(0.4))
                }
                .buttonStyle(.plain)
                Image(nsImage: NSWorkspace.shared.icon(forFile: f.path)).resizable().frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text(f.name).font(.system(size: 15, weight: .medium)).lineLimit(1)
                    Text(breadcrumb(f.path)).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.5)).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
                Text(model.sizes[f.path].map { Fmt.bytes($0) } ?? "…").font(.system(size: 14, weight: .medium)).monospacedDigit()
                Button { revealInFinder(f.path) } label: { Image(systemName: "magnifyingglass") }.buttonStyle(.plain)
                    .foregroundStyle(.white.opacity(0.5)).help("Показать в Finder")
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .opacity(on ? 1 : 0.6)
            Divider().overlay(Color.white.opacity(0.06)).padding(.leading, 16)
        }
    }

    /// "Users › user › Library › Application Support › Google", as Pearcleaner shows the location.
    func breadcrumb(_ path: String) -> String {
        (path as NSString).deletingLastPathComponent.split(separator: "/").joined(separator: "  ›  ")
    }

    var bottomBar: some View {
        HStack(spacing: 18) {
            Button(model.checked.isEmpty ? "Выбрать все" : "Снять выделение со всех") {
                if model.checked.isEmpty {
                    model.checked = Set(model.files.map(\.path)); model.resetOnly = false
                } else {
                    model.checked = []; model.resetOnly = true
                }
            }
            Divider().frame(height: 18)
            Button { confirm = true } label: {
                Label(model.working ? "Удаляю…" : "\(model.resetOnly ? "Сбросить" : "Удалить") \(Fmt.bytes(model.checkedBytes))", systemImage: "trash")
            }
            .disabled(model.checked.isEmpty || model.working)
        }
        .buttonStyle(.plain)
        .font(.system(size: 14, weight: .semibold))
        .foregroundStyle(Color(hex: 0x5AA8FF))
        .padding(.horizontal, 22).padding(.vertical, 11)
        .background(Capsule().fill(Color(hex: 0x1C2333).opacity(0.96)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.12)))
        .padding(.bottom, 14)
    }

    // MARK: Orphans tab

    var orphansTab: some View {
        Card(padding: 0, stretch: true) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Остатки удалённых программ").font(.headline)
                        Text("Папки и настройки с Bundle ID программ, которых нет на Mac. Отмечайте только знакомое.")
                            .font(.caption).foregroundStyle(.white.opacity(0.6))
                    }
                    Spacer()
                    Button("Найти заново") { model.scanOrphans() }.buttonStyle(PillButtonStyle())
                    Button("Выбрать все") { model.orphanChecked = Set(model.orphans.map(\.id)) }.buttonStyle(PillButtonStyle())
                    Button("В Корзину \(Fmt.bytes(model.orphanCheckedBytes))") { confirmOrphans = true }
                        .buttonStyle(PillButtonStyle(tint: Color(hex: 0xFF6B6B), prominent: true))
                        .disabled(model.orphanChecked.isEmpty || model.working)
                }
                .padding(16)
                Divider().overlay(Color.white.opacity(0.1))
                if model.orphansLoading { Spinner(label: "Ищу остатки…").padding(16) }
                if !model.orphansLoading && model.orphans.isEmpty { Text("Остатков не найдено.").foregroundStyle(.white.opacity(0.6)).padding(16) }
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(model.orphans) { g in orphanRow(g) }
                    }
                }
            }
        }
    }

    func orphanRow(_ g: OrphanGroup) -> some View {
        let on = model.orphanChecked.contains(g.id)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                Button { if on { model.orphanChecked.remove(g.id) } else { model.orphanChecked.insert(g.id) } } label: {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.system(size: 19))
                        .foregroundStyle(on ? Color(hex: 0x2F8CFF) : .white.opacity(0.4))
                }
                .buttonStyle(.plain)
                Text(g.bundleID).font(.system(size: 14, weight: .medium))
                Spacer()
                Text(Fmt.bytes(model.orphanBytes(g))).monospacedDigit()
            }
            ForEach(g.files, id: \.self) { f in
                HStack {
                    Text(Fmt.shortPath(f)).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.5)).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button { revealInFinder(f) } label: { Image(systemName: "magnifyingglass").font(.caption) }.buttonStyle(.plain)
                        .foregroundStyle(.white.opacity(0.45))
                }
                .padding(.leading, 31)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 9)
    }
}

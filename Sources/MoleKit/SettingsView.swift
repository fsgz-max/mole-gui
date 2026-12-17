import SwiftUI
import ServiceManagement

enum SettingsTab: String, CaseIterable, Identifiable {
    case general = "Основные", menubar = "Строка меню", clock = "Часы и пояса", notifications = "Уведомления", cleanup = "Очистка"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .menubar: return "menubar.rectangle"
        case .clock: return "globe"
        case .notifications: return "bell"
        case .cleanup: return "sparkles"
        }
    }
}

/// «Настройки»: everything that changes how the app looks and behaves, in one place.
struct SettingsView: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ScreenHeader(screen: .settings, subtitle: "Язык, запуск, показатели в строке меню, часы, уведомления и очистка") {
                    Picker("", selection: $app.settingsTab) {
                        ForEach(SettingsTab.allCases) { Label(LocalizedStringKey($0.rawValue), systemImage: $0.symbol).tag($0) }
                    }
                    .labelsHidden().pickerStyle(.segmented).frame(width: 560)
                }
                switch app.settingsTab {
                case .general: GeneralSettings()
                case .menubar: MenuBarView()
                case .clock: TimeZoneSettings()
                case .notifications: NotificationSettings()
                case .cleanup: CleanupSettings()
                }
            }
            .padding(24)
        }
    }
}

/// Small helper: a toggle with a second line of explanation.
struct ExplainedToggle: View {
    let title: String
    let note: String
    @Binding var isOn: Bool
    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(loc: title)
                Text(loc: note).font(.caption).foregroundStyle(Theme.secondary)
                    .lineLimit(4).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
    }
}

// MARK: Основные

struct GeneralSettings: View {
    @EnvironmentObject var settings: MonitorSettings
    @UIState private var loginStatus = SMAppService.mainApp.status
    @AppStorage(Appearance.key) private var appearance = Appearance.system.rawValue

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 14) {
                Card {
                    VStack(alignment: .leading, spacing: 12) {
                        Label("Язык", systemImage: "globe").font(.headline)
                        LanguageRow()
                        Text("Английский перевод частичный: часть подсказок и данные от Mole остаются по-русски.")
                            .font(.caption).foregroundStyle(Theme.secondary)
                    }
                }
                Card {
                    VStack(alignment: .leading, spacing: 12) {
                        Label("Оформление", systemImage: "circle.lefthalf.filled").font(.headline)
                        Picker("", selection: $appearance) {
                            ForEach(Appearance.allCases) { Text(loc: $0.title).tag($0.rawValue) }
                        }
                        .labelsHidden().pickerStyle(.segmented)
                        Text("Окна в строке меню всегда тёмные, как сама строка меню.")
                            .font(.caption).foregroundStyle(Theme.secondary)
                    }
                }
                Card {
                    VStack(alignment: .leading, spacing: 12) {
                        Label("Обновления", systemImage: "arrow.down.circle").font(.headline)
                        UpdateSettingsRow()
                    }
                }
                SectionsCard()
            }
            Card {
                VStack(alignment: .leading, spacing: 14) {
                    Label("Запуск и окно", systemImage: "power").font(.headline)
                    ExplainedToggle(title: "Запускать при входе в систему", note: loginText,
                                    isOn: Binding(get: { loginStatus == .enabled || loginStatus == .requiresApproval }, set: { setLogin($0) }))
                    MoreInfo(text: Text("Окно — обычная программа: значок в Dock, пока оно открыто; ⌘Q или закрытие окна его завершают. Показатели в строке меню работают отдельно (Mole GUI Monitor) и остаются. Убрать их — правый клик по показателям → «Выключить показатели»."),
                             title: "Окно и показатели в строке меню")
                    ExplainedToggle(title: "Горячая клавиша ⌥⌘M", note: "Открывает Mole GUI из любой программы.", isOn: $settings.hotkey)
                    Button("Выйти полностью (выключить показатели)") { AppDelegate.shared?.quitEverything() }.buttonStyle(PillButtonStyle())
                }
            }
        }
        .onAppear { loginStatus = SMAppService.mainApp.status }
    }

    var loginText: String {
        switch loginStatus {
        case .enabled: return "Включено"
        case .requiresApproval: return "Разрешите в Системных настройках → Основные → Объекты входа"
        default: return "Выключено"
        }
    }

    func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("MoleGUI: login item: \(error)")
        }
        loginStatus = SMAppService.mainApp.status
        if loginStatus == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }
}

// MARK: Уведомления

struct NotificationSettings: View {
    @EnvironmentObject var settings: MonitorSettings
    @EnvironmentObject var watchers: Watchers

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Пороги показателей", systemImage: "gauge.with.dots.needle.67percent").font(.headline)
                    threshold("Процессор загружен больше", $settings.cpuAbove, [0, 70, 80, 90, 95], "%")
                    threshold("Память занята больше", $settings.ramAbove, [0, 80, 90, 95], "%")
                    threshold("Процессор горячее", $settings.tempAbove, [0, 80, 90, 95], "°C")
                    threshold("Батарея меньше", $settings.batteryBelow, [0, 10, 20, 30], "%")
                    threshold("Свободно на диске меньше", $settings.diskFreeBelowGB, [0, 10, 20, 50], "ГБ")
                    Text("Не чаще раза в 15 минут на каждый показатель.").font(.caption).foregroundStyle(Theme.tertiary)
                }
            }
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    Label("Слежение", systemImage: "eye").font(.headline)
                    ExplainedToggle(title: "Новые объекты автозапуска",
                                    note: "Уведомление, когда в LaunchAgents или LaunchDaemons появляется новый файл — так ставятся и программы, и вирусы.",
                                    isOn: $watchers.watchAutostart)
                    ExplainedToggle(title: "Программы в Корзине",
                                    note: "Когда программу перетащили в Корзину, Mole GUI предложит найти её остатки.",
                                    isOn: $watchers.watchTrash)
                    Text("Новая версия Mole GUI и плановая проверка мусора тоже приходят уведомлением: их включают во вкладках «Основные» и «Очистка».")
                        .font(.caption).foregroundStyle(Theme.tertiary)
                }
            }
        }
    }

    func threshold(_ title: String, _ value: Binding<Int>, _ options: [Int], _ unit: String) -> some View {
        HStack {
            Text(loc: title).foregroundStyle(Theme.text)
            Spacer()
            Picker("", selection: Binding(get: { value.wrappedValue }, set: { v in
                value.wrappedValue = v
                if v > 0 { SystemMonitor.requestNotifications() }
            })) {
                ForEach(options, id: \.self) { Text($0 == 0 ? "выкл" : "\($0) \(unit)").tag($0) }
            }
            .labelsHidden().frame(width: 110)
        }
    }
}

// MARK: Очистка

struct CleanupSettings: View {
    @EnvironmentObject var watchers: Watchers
    @EnvironmentObject var app: AppState

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    Label("Проверка мусора", systemImage: "calendar.badge.clock").font(.headline)
                    HStack {
                        Text("Проверять автоматически").foregroundStyle(Theme.text)
                        Spacer()
                        Picker("", selection: $watchers.scheduleDays) {
                            Text("выкл").tag(0); Text("каждый день").tag(1); Text("раз в 3 дня").tag(3)
                            Text("раз в неделю").tag(7); Text("раз в 2 недели").tag(14)
                        }
                        .labelsHidden().frame(width: 170)
                    }
                    Text("Только от сети. Mole ищет мусор и присылает уведомление; удаляете вы сами.")
                        .font(.caption).foregroundStyle(Theme.secondary)
                    if let last = watchers.lastScan {
                        Text("последняя: \(last.formatted(date: .abbreviated, time: .shortened)) — \(watchers.lastScanResult ?? "")")
                            .font(.caption).foregroundStyle(Theme.secondary)
                    }
                    ExplainedToggle(title: "Обновлять предпросмотр в фоне",
                                    note: "Раз в 3 часа, только от сети и без уведомлений: «Обзор» и «Очистка» открываются со свежими цифрами. Ничего не удаляет.",
                                    isOn: $watchers.quietPreview)
                }
            }
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    Label("Защищённые папки", systemImage: "lock.shield").font(.headline)
                    ProtectedNote()
                    Text("Папки и файлы, которые очистка и удаление программ не трогают никогда, настраиваются в белом списке Mole.")
                        .font(.caption).foregroundStyle(Theme.secondary)
                    Button("Открыть белый список") { app.screen = .whitelist }.buttonStyle(PillButtonStyle(tint: Screen.whitelist.tint, prominent: true))
                }
            }
        }
    }
}

/// Hide what you do not use: the sidebar shows only the sections you keep. Visits are counted on this Mac only.
struct SectionsCard: View {
    @EnvironmentObject var app: AppState

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Label("Разделы в боковой панели", systemImage: "sidebar.left").font(.headline)
                Text("Скройте то, чем не пользуетесь. Рядом — сколько раз раздел открывали (считается только на этом Mac).")
                    .font(.caption).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                ForEach(Screen.allCases.filter { !AppState.alwaysShown.contains($0) }) { s in
                    Toggle(isOn: Binding(get: { app.isShown(s) },
                                         set: { on in if on { app.hiddenScreens.remove(s.rawValue) } else { app.hiddenScreens.insert(s.rawValue) } })) {
                        HStack(spacing: 8) {
                            AppIconTile(symbol: s.symbol, tint: s.tint, size: 20)
                            Text(loc: s.title)
                            Spacer()
                            Text("\(AppState.visits(s))").font(.caption.monospacedDigit()).foregroundStyle(Theme.tertiary)
                        }
                    }
                    .toggleStyle(.switch)
                }
            }
        }
    }
}

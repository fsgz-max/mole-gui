import SwiftUI
import ServiceManagement
import Combine
import AppKit

/// The window app. `Sources/MoleGUI/main.swift` starts it; the menu bar is the agent's job (`MonitorAgent`).
public struct MoleGUIApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    public init() {}

    public var body: some Scene {
        Window("Mole", id: "main") {
            RootView()
                .environmentObject(delegate.app)
                .environmentObject(delegate.clean)
                .environmentObject(delegate.status)
                .environmentObject(delegate.analyze)
                .environmentObject(delegate.uninstall)
                .environmentObject(delegate.monitorSettings)
                .environmentObject(delegate.monitor)
                .environmentObject(delegate.optimize)
                .environmentObject(delegate.security)
                .environmentObject(delegate.whitelist)
                .environmentObject(delegate.watchers)
                .environmentObject(delegate.brew)
                .environmentObject(delegate.tools)
                .environmentObject(delegate.updates)
                .frame(minWidth: 1060, minHeight: 700)
                .onAppear {
                    LaunchOptions.apply(app: delegate.app, clean: delegate.clean, analyze: delegate.analyze, uninstall: delegate.uninstall)
                }
                .onOpenURL { AppBridge.handle($0) }
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appSettings) {
                Button("Настройки…") { delegate.app.screen = .settings }.keyboardShortcut(",")
            }
            CommandGroup(before: .sidebar) {
                ForEach(Screen.allCases.filter { $0 != .settings }) { screen in
                    Button(LocalizedStringKey(screen.title)) { delegate.app.screen = screen }
                        .keyboardShortcut(screen.shortcut)
                }
                Divider()
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    // Each screen's model is made when the screen first needs it.
    lazy var app = AppState()
    lazy var clean = CleanModel()
    lazy var status = StatusModel()
    lazy var analyze = AnalyzeModel()
    lazy var uninstall = UninstallModel()
    lazy var optimize = OptimizeModel()
    lazy var security = SecurityModel()
    lazy var whitelist = WhitelistModel()
    lazy var watchers = Watchers()
    lazy var brew = BrewModel()
    lazy var tools = MoleToolsModel()
    lazy var updates = UpdateChecker()
    lazy var monitorSettings = MonitorSettings()
    /// Only for the menu-bar settings preview and the history cards; the real monitor runs in the agent.
    lazy var monitor = SystemMonitor(settings: monitorSettings)
    private var launchedAtLogin = false

    /// NSApp.delegate is SwiftUI's adaptor, not this object: keep a direct reference for AppKit callers.
    static weak var shared: AppDelegate?

    var isDevRun: Bool { LaunchOptions.has("--snapshot") || LaunchOptions.has("--threat-report") || LaunchOptions.has("--dump-menubar")
        || LaunchOptions.has("--write-terminal-scripts") || LaunchOptions.has("--list-windows") }

    func applicationWillFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        // Started as the login item: only start the menu-bar agent, no window.
        let event = NSAppleEventManager.shared().currentAppleEvent
        launchedAtLogin = event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        if !launchedAtLogin, SMAppService.mainApp.status == .enabled, let boot = SystemClock.bootTime,
           Date().timeIntervalSince(boot) < 180 {
            launchedAtLogin = true
        }
    }

    func quitForReal() { NSApp.terminate(nil) }

    /// «Выйти полностью»: the indicators too.
    func quitEverything() {
        AgentControl.quit()
        NSApp.terminate(nil)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Whitelist.recoverIfNeeded()
        AppBridge.appState = app
        if let dir = LaunchOptions.value("--dump-menubar") {
            DevDump.run(to: dir, monitor: monitor, settings: monitorSettings)
            return
        }
        if !isDevRun { AgentControl.ensureRunning() }
        if launchedAtLogin && !isDevRun {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { NSApp.terminate(nil) }
            return
        }
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        if LaunchOptions.has("--list-windows") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                for w in NSApp.windows { print("window id=\(w.identifier?.rawValue ?? "nil") title=\(w.title) class=\(type(of: w)) visible=\(w.isVisible)") }
                print("policy=\(NSApp.activationPolicy().rawValue)")
                fflush(stdout)
                NSApp.terminate(nil)
            }
        }
        if LaunchOptions.has("--enable-login") {
            try? SMAppService.mainApp.register()
            print("login item: \(SMAppService.mainApp.status.rawValue)")
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        urls.forEach { AppBridge.handle($0) }
    }

    /// The window is the app: closing it quits; the menu-bar agent keeps running.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { AppBridge.showMain(app.screen) }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Stop Mole first, then put the whitelist back: a cleanup must never
        // keep running after its temporary exclusions are gone.
        MoleJob.stopAll()
        Whitelist.restore()
    }
}

@MainActor
final class AppState: ObservableObject {
    @Published var screen: Screen = .overview {
        didSet { if screen != oldValue { Self.countVisit(screen) } }
    }
    /// The short introduction: once, on a Mac where the app was never opened (`--intro` shows it anyway).
    @Published var showIntro: Bool = LaunchOptions.has("--intro") || (
        !UserDefaults.standard.bool(forKey: "intro.shown") && AppState.visits(.overview) == 0 && AppState.visits(.clean) == 0
            && !LaunchOptions.has("--snapshot") && !LaunchOptions.has("--dump-menubar"))
    /// Sections the user hid from the sidebar (Settings → Основные → «Разделы»).
    @Published var hiddenScreens: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "sidebar.hidden") ?? []) {
        didSet { UserDefaults.standard.set(Array(hiddenScreens).sorted(), forKey: "sidebar.hidden") }
    }
    /// Always in the sidebar: the start screen, cleaning and the settings themselves.
    static let alwaysShown: Set<Screen> = [.overview, .clean, .settings]

    func isShown(_ s: Screen) -> Bool { Self.alwaysShown.contains(s) || !hiddenScreens.contains(s.rawValue) }

    /// How often each section was opened, kept on this Mac only: helps decide what to hide.
    static func visits(_ s: Screen) -> Int { UserDefaults.standard.integer(forKey: "usage.\(s.rawValue)") }
    static func countVisit(_ s: Screen) {
        UserDefaults.standard.set(visits(s) + 1, forKey: "usage.\(s.rawValue)")
    }
    @Published var moleVersion: String?
    @Published var moleMissing = Mole.path == nil
    @Published var settingsTab: SettingsTab = .general

    init() {
        Task { self.moleVersion = await Mole.version() }
    }
}

struct RootView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(Appearance.key) private var appearance = Appearance.system.rawValue
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 236, ideal: 248, max: 290)
        } detail: {
            ZStack {
                ScreenBackground(screen: app.screen)
                if app.moleMissing {
                    MissingMoleView()
                } else {
                    Group {
                        switch app.screen {
                        case .overview: OverviewView()
                        case .clean: CleanView()
                        case .optimize: OptimizeView()
                        case .analyze: AnalyzeView()
                        case .uninstall: UninstallView()
                        case .status: StatusView()
                        case .settings: SettingsView()
                        case .security: SecurityView()
                        case .whitelist: WhitelistView()
                        }
                    }
                    .foregroundStyle(Theme.text)
                    .tint(app.screen.tint)
                    .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: app.screen)
        }
        .sheet(isPresented: $app.showIntro, onDismiss: { UserDefaults.standard.set(true, forKey: "intro.shown") }) {
            IntroSheet { app.showIntro = false }
        }
        .background(WindowAccessor())
        .onAppear {
            AppBridge.openWindow = { openWindow(id: "main") }
            Appearance.apply(appearance)
        }
        .onChange(of: appearance) { Appearance.apply(appearance) }
    }
}

struct Sidebar: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var clean: CleanModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 30, height: 30)
                Text("Mole").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text)
            }
            .padding(.horizontal, 20).padding(.top, 40).padding(.bottom, 18)

            ScrollView {
                VStack(spacing: 2) {
                    ForEach(Screen.allCases.filter { app.isShown($0) }) { screen in
                        SidebarRow(screen: screen, selected: app.screen == screen, busy: screen == .clean && clean.busy) {
                            app.screen = screen
                        }
                    }
                }
                .padding(.horizontal, 10)
            }

            VersionFooter()
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Theme.sidebar.ignoresSafeArea())
        .overlay(alignment: .trailing) { Theme.line.frame(width: 1).ignoresSafeArea() }
    }
}

/// One section in the sidebar: grey symbol and text, the section colour only when it is open.
struct SidebarRow: View {
    let screen: Screen
    let selected: Bool
    var busy = false
    let action: () -> Void
    @UIState private var hover = false

    var title: some View {
        Text(loc: screen.title)
            .font(.system(size: 13, weight: selected ? .semibold : .regular))
            .foregroundStyle(selected ? Theme.strong : Theme.text.opacity(0.85))
            .lineLimit(1)
    }

    @ViewBuilder func trailing(hint: Bool) -> some View {
        if busy {
            ProgressView().controlSize(.mini)
        } else if hint {
            Text(screen.shortcutText).font(.system(size: 11)).foregroundStyle(Theme.tertiary)
                .opacity(selected || hover ? 1 : 0.7)
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: screen.symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(selected ? screen.tint : Theme.tertiary)
                    .frame(width: 20)
                // The shortcut hint shows only when the whole title still fits beside it.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 4) {
                        title
                        Spacer(minLength: 6)
                        trailing(hint: true)
                    }
                    HStack(spacing: 4) {
                        title
                        Spacer(minLength: 0)
                        trailing(hint: false)
                    }
                }
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 34)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(selected ? Theme.raised : (hover ? Theme.hover : Color.clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(Text(loc: screen.title) + Text(verbatim: "  \(screen.shortcutText)"))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint(Text(screen.shortcutText))
    }
}

struct MissingMoleView: View {
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "shippingbox").font(.system(size: 56))
            Text("Mole не установлен").font(.title.bold())
            Text("Приложение — оболочка для консольной программы Mole. Установите её через Homebrew:")
                .foregroundStyle(Theme.secondary)
            Text("brew install mole").font(.system(.title3, design: .monospaced)).textSelection(.enabled)
                .padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Theme.raised))
            Button("Установить в Терминале") { TerminalLauncher.installMole() }.buttonStyle(PillButtonStyle())
        }
        .foregroundStyle(Theme.text)
    }
}

/// Window chrome: transparent title bar so the gradient runs to the top.
struct WindowAccessor: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async {
            guard let w = v.window else { return }
            w.titlebarAppearsTransparent = true
            w.isMovableByWindowBackground = true
            w.setContentSize(NSSize(width: 1180, height: 780))
            w.center()
            Snapshotter.shared.window = w
        }
        return v
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// First launch: what the app is and the four things worth knowing, in one screen.
struct IntroSheet: View {
    let done: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Добро пожаловать в Mole GUI").font(.system(size: 20, weight: .bold))
                    Text("Окно для Mole — бесплатной программы очистки Mac из Homebrew.")
                        .font(.system(size: 13)).foregroundStyle(Theme.secondary)
                }
            }
            point("list.bullet.rectangle", "Сначала список, потом удаление",
                  "Ничего не удаляется без предпросмотра и вашего подтверждения. Индекс MCP, данные Claude, Android SDK и Gradle защищены всегда.")
            point("menubar.rectangle", "Показатели в строке меню",
                  "Процессор, память, диск и сеть работают отдельно от окна. Настроить — в «Настройках», выключить — правым кликом по ним.")
            point("bell", "Уведомления",
                  "Только о найденном мусоре по расписанию и об обновлениях. Что присылать, выбирается в «Настройки» → «Уведомления».")
            point("lock", "Пароль администратора",
                  "Приложение его не хранит и не видит. Если он нужен, его спрашивает сама macOS или Терминал.")
            HStack {
                Spacer()
                Button("Начать", action: done)
                    .buttonStyle(PillButtonStyle(tint: Screen.overview.tint, prominent: true, large: true))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(28)
        .frame(width: 520)
        .background(Theme.card)
        .foregroundStyle(Theme.text)
    }

    func point(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.system(size: 16)).foregroundStyle(Screen.overview.tint).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(loc: title).font(.system(size: 14, weight: .semibold))
                Text(loc: text).font(.system(size: 13)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The window's look: as macOS is set, or always dark / always light (Settings → Основные).
enum Appearance: String, CaseIterable, Identifiable {
    case system, dark, light
    static let key = "appearance"
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return "Как в системе"
        case .dark: return "Тёмное"
        case .light: return "Светлое"
        }
    }

    @MainActor static func apply(_ raw: String) {
        switch Appearance(rawValue: raw) ?? .system {
        case .system: NSApp.appearance = nil
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        }
    }
}

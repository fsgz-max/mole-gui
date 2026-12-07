import SwiftUI
import ServiceManagement
import Combine
import AppKit

@main
struct MoleGUIApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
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
                .preferredColorScheme(.dark)
                .frame(minWidth: 1060, minHeight: 700)
                .onAppear {
                    LaunchOptions.apply(app: delegate.app, clean: delegate.clean, analyze: delegate.analyze, uninstall: delegate.uninstall)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let app = AppState()
    let clean = CleanModel()
    let status = StatusModel()
    let analyze = AnalyzeModel()
    let uninstall = UninstallModel()
    let optimize = OptimizeModel()
    let security = SecurityModel()
    let whitelist = WhitelistModel()
    let watchers = Watchers()
    let brew = BrewModel()
    let tools = MoleToolsModel()
    let updates = UpdateChecker()
    let monitorSettings = MonitorSettings()
    lazy var monitor = SystemMonitor(settings: monitorSettings)
    private(set) var menuBar: MenuBarController?
    private let hotKey = HotKey()
    private var hotKeyWatch: Any?
    private var launchedAtLogin = false

    /// NSApp.delegate is SwiftUI's adaptor, not this object: keep a direct reference for AppKit callers.
    static weak var shared: AppDelegate?

    func applicationWillFinishLaunching(_ notification: Notification) {
        AppDelegate.shared = self
        // Started as a login item: stay in the menu bar, no window, like Stats.
        let event = NSAppleEventManager.shared().currentAppleEvent
        launchedAtLogin = event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
        // Fallback: started right after login by the login item (some launches carry no login flag).
        if !launchedAtLogin, SMAppService.mainApp.status == .enabled, let boot = SystemClock.bootTime,
           Date().timeIntervalSince(boot) < 180 {
            launchedAtLogin = true
        }
    }

    /// Menu-bar-only (no Dock icon) unless the user wants the icon or no widget is shown.
    var dockPolicy: NSApplication.ActivationPolicy {
        monitorSettings.anyOn && !monitorSettings.dockIcon ? .accessory : .regular
    }

    // MARK: Quit keeps the menu bar

    private var allowQuit = false
    private var powerOff = false

    /// Full quit (menu-bar widgets too): from our menus, developer flags, logout or shutdown.
    func quitForReal() {
        allowQuit = true
        NSApp.terminate(nil)
    }

    /// «Завершить» in the Dock or ⌘Q only closes the window while menu-bar widgets are on.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if allowQuit || powerOff || !monitorSettings.anyOn || systemIsQuitting() { return .terminateNow }
        for w in NSApp.windows where w.identifier?.rawValue == "main" { w.close() }
        NSApp.setActivationPolicy(.accessory)
        if !UserDefaults.standard.bool(forKey: "hint.quitKeepsMenuBar") {
            UserDefaults.standard.set(true, forKey: "hint.quitKeepsMenuBar")
            watchers.notify(id: "hint.quit", title: "Показатели остаются в строке меню",
                            body: "Окно Mole GUI закрыто. Выключить и показатели: правый клик по ним → «Выйти из Mole GUI».",
                            info: ["action": "menubar"])
        }
        return .terminateCancel
    }

    /// Logout, restart and shutdown send a quit event with a reason: never block those.
    private func systemIsQuitting() -> Bool {
        guard let e = NSAppleEventManager.shared().currentAppleEvent,
              e.eventClass == kCoreEventClass, e.eventID == kAEQuitApplication else { return false }
        return e.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason)) != nil
    }

    /// Right-click on the Dock icon: a way to switch everything off.
    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        let item = NSMenuItem(title: "Выключить показатели и выйти", action: #selector(dockQuit), keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        return menu
    }

    @objc private func dockQuit() { quitForReal() }

    func applyDockPolicy() {
        let windowOpen = NSApp.windows.contains { $0.identifier?.rawValue == "main" && $0.isVisible }
        NSApp.setActivationPolicy(windowOpen ? dockPolicy : (monitorSettings.anyOn ? .accessory : .regular))
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Whitelist.recoverIfNeeded()
        AppBridge.appState = app
        if let dir = LaunchOptions.value("--dump-menubar") {
            DevDump.run(to: dir, monitor: monitor, settings: monitorSettings)
            return
        }
        monitor.start()
        menuBar = MenuBarController(monitor: monitor, settings: monitorSettings)
        watchers.start()
        updates.start()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.powerOff = true }
        }
        HotKey.action = { [weak self] in AppBridge.showMain(self?.app.screen ?? .overview) }
        hotKey.enable(monitorSettings.hotkey)
        hotKeyWatch = monitorSettings.$hotkey.dropFirst().sink { [weak self] on in self?.hotKey.enable(on) }
        if let name = LaunchOptions.value("--open-popover"), let m = MonitorModule(rawValue: name) {
            // Developer check: open a popup without clicking, e.g. to measure CPU while charts glide.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.menuBar?.show(m) }
        }
        if LaunchOptions.has("--list-windows") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                for w in NSApp.windows { print("window id=\(w.identifier?.rawValue ?? "nil") title=\(w.title) class=\(type(of: w)) visible=\(w.isVisible)") }
                print("policy=\(NSApp.activationPolicy().rawValue)")
                fflush(stdout)
                AppDelegate.shared?.quitForReal()
            }
        }
        if LaunchOptions.has("--check-statusitems") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                print(self.menuBar?.report() ?? "no menu bar")
                fflush(stdout)
                AppDelegate.shared?.quitForReal()
            }
        }
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { [weak self] note in
            guard let w = note.object as? NSWindow, w.identifier?.rawValue == "main" else { return }
            Task { @MainActor in self?.mainWindowClosed() }
        }
        if launchedAtLogin && monitorSettings.anyOn {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                NSApp.windows.first { $0.identifier?.rawValue == "main" }?.close()
                NSApp.setActivationPolicy(.accessory)
            }
        } else {
            NSApp.setActivationPolicy(dockPolicy)
            NSApp.activate(ignoringOtherApps: true)
        }
        if LaunchOptions.has("--enable-login") {
            try? SMAppService.mainApp.register()
            print("login item: \(SMAppService.mainApp.status.rawValue)")
        }
    }

    private func mainWindowClosed() {
        if monitorSettings.anyOn { NSApp.setActivationPolicy(.accessory) }
    }

    /// With menu-bar items on, closing the window keeps the monitor running (as Stats did).
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !monitorSettings.anyOn }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { AppBridge.showMain(app.screen) }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Stop Mole first, then put the whitelist back: a cleanup must never
        // keep running after its temporary exclusions are gone.
        MoleJob.stopAll()
        Whitelist.restore()
        monitor.saveHistory()
        monitor.longHistory.save()
    }
}

@MainActor
final class AppState: ObservableObject {
    @Published var screen: Screen = .overview
    @Published var moleVersion: String?
    @Published var moleMissing = Mole.path == nil
    @Published var settingsTab: SettingsTab = .general

    init() {
        Task { self.moleVersion = await Mole.version() }
    }
}

struct RootView: View {
    @EnvironmentObject var app: AppState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 210, ideal: 220, max: 260)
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
                    .foregroundStyle(.white)
                    .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: app.screen)
        }
        .background(WindowAccessor())
        .onAppear { AppBridge.openWindow = { openWindow(id: "main") } }
    }
}

struct Sidebar: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var clean: CleanModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Mole").font(.system(size: 17, weight: .bold, design: .rounded))
                    Text("очистка и монитор").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 14).padding(.top, 34).padding(.bottom, 14)

            List(selection: Binding(get: { app.screen }, set: { if let s = $0 { app.screen = s } })) {
                ForEach(Screen.allCases) { screen in
                    HStack(spacing: 10) {
                        AppIconTile(symbol: screen.symbol, tint: screen.tint, size: 24)
                        Text(loc: screen.title).font(.system(size: 13, weight: .medium))
                        Spacer()
                        if screen == .clean && clean.busy { ProgressView().controlSize(.mini) }
                    }
                    .padding(.vertical, 3)
                    .tag(screen)
                }
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)

            Spacer()
            VersionFooter()
        }
    }
}

struct MissingMoleView: View {
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "shippingbox").font(.system(size: 56))
            Text("Mole не установлен").font(.title.bold())
            Text("Приложение — оболочка для консольной программы Mole. Установите её через Homebrew:")
                .foregroundStyle(.white.opacity(0.75))
            Text("brew install mole").font(.system(.title3, design: .monospaced)).textSelection(.enabled)
                .padding(10).background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.1)))
            Button("Установить в Терминале") { TerminalLauncher.installMole() }.buttonStyle(PillButtonStyle())
        }
        .foregroundStyle(.white)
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

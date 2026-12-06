import SwiftUI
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
        HotKey.action = { [weak self] in AppBridge.showMain(self?.app.screen ?? .overview) }
        hotKey.enable(monitorSettings.hotkey)
        hotKeyWatch = monitorSettings.$hotkey.dropFirst().sink { [weak self] on in self?.hotKey.enable(on) }
        if let name = LaunchOptions.value("--open-popover"), let m = MonitorModule(rawValue: name) {
            // Developer check: open a popup without clicking, e.g. to measure CPU while charts glide.
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.menuBar?.show(m) }
        }
        if LaunchOptions.has("--check-statusitems") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                print(self.menuBar?.report() ?? "no menu bar")
                fflush(stdout)
                NSApp.terminate(nil)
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
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func mainWindowClosed() {
        if monitorSettings.anyOn && monitorSettings.hideDock { NSApp.setActivationPolicy(.accessory) }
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
                        case .menubar: MenuBarView()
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
                        Text(screen.title).font(.system(size: 13, weight: .medium))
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
            VStack(alignment: .leading, spacing: 3) {
                Label(app.moleVersion.map { "Mole \($0)" } ?? "Mole", systemImage: "terminal")
                Text(Mole.path ?? "не установлен").foregroundStyle(.tertiary)
            }
            .font(.caption).foregroundStyle(.secondary)
            .padding(14)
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

import SwiftUI

/// Once a day: is there a newer Mole GUI on GitHub, or a newer Mole in Homebrew?
/// The GitHub request carries nothing but the app's name and version.
@MainActor
final class UpdateChecker: ObservableObject {
    static let repo = "fsgz-max/mole-gui"
    private let d = UserDefaults.standard

    @Published var enabled: Bool { didSet { d.set(enabled, forKey: "updates.check"); if enabled { Task { await check() } } } }
    @Published private(set) var latest: String?
    @Published private(set) var releaseURL = URL(string: "https://github.com/\(UpdateChecker.repo)/releases")!
    @Published private(set) var moleLatest: String?
    @Published private(set) var checkedAt: Date?
    @Published private(set) var checking = false
    @Published private(set) var error: String?
    private var timer: Timer?

    static var current: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }
    var appUpdate: String? { latest.flatMap { Self.isNewer($0, than: Self.current) ? $0 : nil } }

    init() {
        enabled = d.object(forKey: "updates.check") as? Bool ?? true
    }

    func start() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.checkIfDue() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in Task { await self?.checkIfDue() } }
    }

    private func checkIfDue() async {
        let last = d.object(forKey: "updates.lastCheck") as? Date ?? .distantPast
        guard enabled, Date().timeIntervalSince(last) > 20 * 3600 else { return }
        await check()
    }

    func check() async {
        guard !checking else { return }
        checking = true
        defer { checking = false }
        error = nil
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(Self.repo)/releases/latest")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("MoleGUI/\(Self.current)", forHTTPHeaderField: "User-Agent")
        req.timeoutInterval = 20
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 200, let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any], let tag = obj["tag_name"] as? String {
                latest = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
                if let s = obj["html_url"] as? String, let u = URL(string: s) { releaseURL = u }
            } else if code != 404 {
                error = "GitHub ответил кодом \(code)"
            }
        } catch {
            self.error = "Нет связи с GitHub"
        }
        moleLatest = await Task.detached { Self.newerMole() }.value
        checkedAt = Date()
        d.set(Date(), forKey: "updates.lastCheck")
        notifyOnce()
    }

    /// `brew outdated mole` without updating Homebrew's own index (that is slow and changes files).
    nonisolated static func newerMole() -> String? {
        guard let brew = BrewModel.brew else { return nil }
        let out = BrewModel.run(brew, ["outdated", "--json=v2", "--formula", "mole"], autoUpdate: false)
        return BrewModel.parse(out).first { $0.name == "mole" }?.latest
    }

    private func notifyOnce() {
        guard let v = appUpdate, d.string(forKey: "updates.notified") != v else { return }
        d.set(v, forKey: "updates.notified")
        AppDelegate.shared?.watchers.notify(id: "update.\(v)", title: "Доступна Mole GUI \(v)",
                                            body: "У вас \(Self.current). Нажмите, чтобы открыть страницу выпуска на GitHub.",
                                            info: ["action": "update", "url": releaseURL.absoluteString])
    }

    /// "1.10.0" is newer than "1.9.2"; missing parts count as zero.
    nonisolated static func isNewer(_ a: String, than b: String) -> Bool {
        let pa = a.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        let pb = b.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        for i in 0..<max(pa.count, pb.count) {
            let x = i < pa.count ? pa[i] : 0, y = i < pb.count ? pb[i] : 0
            if x != y { return x > y }
        }
        return false
    }
}

/// Sidebar footer: versions, and a button when something can be updated.
struct VersionFooter: View {
    @EnvironmentObject var app: AppState
    @EnvironmentObject var updates: UpdateChecker

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if let v = updates.appUpdate {
                Button { NSWorkspace.shared.open(updates.releaseURL) } label: {
                    Label("Mole GUI \(v) — скачать", systemImage: "arrow.down.circle.fill")
                }
                .buttonStyle(.plain).foregroundStyle(Color(hex: 0x2FD39A))
            }
            if let m = updates.moleLatest {
                Button { TerminalLauncher.brewUpgrade(name: "mole", cask: false) } label: {
                    Label("Mole \(m) — обновить", systemImage: "arrow.down.circle.fill")
                }
                .buttonStyle(.plain).foregroundStyle(Color(hex: 0x2FD39A))
                .help("Откроется Терминал с командой brew upgrade mole.")
            }
            LanguageMenu()
            Label(app.moleVersion.map { "Mole \($0)" } ?? "Mole", systemImage: "terminal")
            Text("Mole GUI \(UpdateChecker.current) · \(Mole.path ?? "Mole не установлен")").foregroundStyle(.tertiary)
        }
        .font(.caption).foregroundStyle(.secondary)
        .padding(14)
    }
}

/// Row for the settings: the daily check and its result.
struct UpdateSettingsRow: View {
    @EnvironmentObject var updates: UpdateChecker

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $updates.enabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Проверять обновления раз в день")
                    Text("Mole GUI — на GitHub (только запрос номера версии), Mole — в Homebrew. Ничего не устанавливается само.")
                        .font(.caption).foregroundStyle(.white.opacity(0.55))
                }
            }
            HStack(spacing: 10) {
                Button(updates.checking ? "Проверяю…" : "Проверить сейчас") { Task { await updates.check() } }
                    .buttonStyle(PillButtonStyle()).disabled(updates.checking)
                Text(status).font(.caption).foregroundStyle(.white.opacity(0.6))
            }
        }
    }

    var status: String {
        if let e = updates.error { return e }
        guard updates.checkedAt != nil else { return "Версия \(UpdateChecker.current)" }
        var parts: [String] = []
        parts.append(updates.appUpdate.map { "есть Mole GUI \($0)" } ?? "Mole GUI \(UpdateChecker.current) — последняя")
        if let m = updates.moleLatest { parts.append("есть Mole \(m)") }
        return parts.joined(separator: " · ")
    }
}

/// Interface language: as the system, Russian or English. Applies after a restart.
struct LanguageRow: View {
    @UIState private var choice = LanguageRow.current

    static var current: String {
        (UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "")?["AppleLanguages"] as? [String])?.first ?? "system"
    }

    var body: some View {
        HStack {
            Text("Язык интерфейса").foregroundStyle(.white.opacity(0.75))
            Spacer()
            Picker("", selection: $choice) {
                Text("Как в системе").tag("system")
                Text(verbatim: "Русский").tag("ru")
                Text(verbatim: "English").tag("en")
            }
            .labelsHidden().frame(width: 150)
            .onChange(of: choice) { _, v in LanguageRow.save(v) }
            if choice != LanguageRow.launched {
                Button("Перезапустить") { LanguageRow.relaunch() }.buttonStyle(PillButtonStyle(prominent: true))
            }
        }
    }

    /// The choice at launch: the picker shows «Перезапустить» only after a change.
    static let launched = current

    static func save(_ v: String) {
        if v == "system" { UserDefaults.standard.removeObject(forKey: "AppleLanguages") }
        else { UserDefaults.standard.set([v], forKey: "AppleLanguages") }
    }

    static func name(_ v: String) -> String {
        switch v { case "ru": return "Русский"; case "en": return "English"; default: return "Как в системе" }
    }

    static func relaunch() {
        let url = Bundle.main.bundleURL
        // The new copy starts after this one has quit, so the menu-bar items do not appear twice.
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 1; /usr/bin/open -n \"$0\"", url.path]
        try? task.run()
        AppDelegate.shared?.quitForReal()
    }
}

/// Globe button at the bottom of the sidebar: pick the language, the app restarts in it.
struct LanguageMenu: View {
    var body: some View {
        Menu {
            ForEach(["system", "ru", "en"], id: \.self) { v in
                Button {
                    guard v != LanguageRow.current else { return }
                    LanguageRow.save(v)
                    LanguageRow.relaunch()
                } label: {
                    if v == LanguageRow.current { Label(v == "system" ? LocalizedStringKey("Как в системе") : LocalizedStringKey(LanguageRow.name(v)), systemImage: "checkmark") }
                    else if v == "system" { Text("Как в системе") }
                    else { Text(verbatim: LanguageRow.name(v)) }
                }
            }
        } label: {
            Label {
                Text("Язык") + Text(verbatim: ": ") + (LanguageRow.current == "system" ? Text("Как в системе") : Text(verbatim: LanguageRow.name(LanguageRow.current)))
            } icon: { Image(systemName: "globe") }
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Язык интерфейса. Приложение перезапустится, показатели в строке меню вернутся через пару секунд.")
    }
}

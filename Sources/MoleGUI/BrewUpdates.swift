import SwiftUI

/// Homebrew updates: `brew outdated` and `brew upgrade`, official Homebrew packages only.
struct BrewUpdate: Identifiable, Hashable {
    let name: String
    let cask: Bool
    let installed: String
    let latest: String
    var id: String { (cask ? "cask:" : "formula:") + name }
}

@MainActor
final class BrewModel: ObservableObject {
    @Published var updates: [BrewUpdate] = []
    @Published var loading = false
    @Published var greedy = false { didSet { check() } }
    @Published var running: Set<String> = []
    @Published var log = ""
    @Published var checkedAt: Date?

    nonisolated static var brew: String? {
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    func check() {
        guard let brew = Self.brew, !loading else { return }
        loading = true
        let greedy = greedy
        Task.detached(priority: .userInitiated) {
            let out = BrewModel.run(brew, ["outdated", "--json=v2"] + (greedy ? ["--greedy"] : []), autoUpdate: false)
            let list = BrewModel.parse(out)
            await MainActor.run { self.updates = list; self.loading = false; self.checkedAt = Date() }
        }
    }

    nonisolated static func parse(_ text: String) -> [BrewUpdate] {
        guard let start = text.firstIndex(of: "{"),
              let json = try? JSONSerialization.jsonObject(with: Data(text[start...].utf8)) as? [String: Any] else { return [] }
        func version(_ any: Any?) -> String {
            if let s = any as? String { return s }
            if let a = any as? [String] { return a.last ?? "" }
            return ""
        }
        var out: [BrewUpdate] = []
        for (key, cask) in [("casks", true), ("formulae", false)] {
            for item in json[key] as? [[String: Any]] ?? [] {
                guard let name = item["name"] as? String else { continue }
                out.append(BrewUpdate(name: name, cask: cask, installed: version(item["installed_versions"]),
                                      latest: version(item["current_version"])))
            }
        }
        return out.sorted { ($0.cask ? 0 : 1, $0.name) < ($1.cask ? 0 : 1, $1.name) }
    }

    nonisolated static func run(_ brew: String, _ args: [String], autoUpdate: Bool) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: brew)
        p.arguments = args
        var env = Mole.environment
        if !autoUpdate { env["HOMEBREW_NO_AUTO_UPDATE"] = "1" }
        env["HOMEBREW_NO_ENV_HINTS"] = "1"
        p.environment = env
        p.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        guard (try? p.run()) != nil else { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }

    /// Upgrades in the background; casks that need an administrator password fail here and go to Terminal.
    func upgrade(_ items: [BrewUpdate]) {
        guard let brew = Self.brew else { return }
        for u in items { running.insert(u.id) }
        Task.detached(priority: .userInitiated) {
            for u in items {
                let out = BrewModel.run(brew, ["upgrade"] + (u.cask ? ["--cask"] : []) + [u.name], autoUpdate: true)
                let needsPassword = out.contains("sudo") && (out.contains("password") || out.contains("a terminal is required"))
                await MainActor.run {
                    self.running.remove(u.id)
                    self.log += "\n▶ brew upgrade \(u.cask ? "--cask " : "")\(u.name)\n" + out.suffix(1500)
                    if needsPassword {
                        self.log += "\nНужен пароль администратора — открываю Терминал.\n"
                        TerminalLauncher.brewUpgrade(name: u.name, cask: u.cask)
                    }
                }
            }
            await MainActor.run { self.check() }
        }
    }
}

struct BrewUpdatesTab: View {
    @EnvironmentObject var brew: BrewModel

    var body: some View {
        Card(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Обновления Homebrew").font(.headline)
                        Text("Программы и инструменты, установленные через Homebrew. Обновление скачивает пакеты только из официального Homebrew.")
                            .font(.caption).foregroundStyle(.white.opacity(0.6))
                    }
                    Spacer()
                    Toggle("и с автообновлением", isOn: $brew.greedy).toggleStyle(.checkbox).font(.caption)
                        .help("Показывать и программы, которые обновляются сами (Brave, Telegram…)")
                    Button("Проверить") { brew.check() }.buttonStyle(PillButtonStyle()).disabled(brew.loading)
                    Button("Обновить все") { brew.upgrade(brew.updates) }
                        .buttonStyle(PillButtonStyle(tint: Screen.uninstall.tint, prominent: true))
                        .disabled(brew.updates.isEmpty || !brew.running.isEmpty)
                }
                .padding(16)
                Divider().overlay(Color.white.opacity(0.1))
                if brew.loading { Spinner(label: "brew outdated…").padding(16) }
                if !brew.loading && brew.updates.isEmpty {
                    Text(brew.checkedAt == nil ? "Нажмите «Проверить»." : "Всё обновлено.").foregroundStyle(.white.opacity(0.6)).padding(16)
                }
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(brew.updates) { u in
                            HStack(spacing: 12) {
                                Image(systemName: u.cask ? "app.badge" : "terminal").frame(width: 22).foregroundStyle(.white.opacity(0.7))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(u.name).font(.system(size: 14, weight: .medium))
                                    Text("\(u.installed) → \(u.latest)").font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.55))
                                }
                                Spacer()
                                Text(u.cask ? "программа" : "инструмент").font(.caption).foregroundStyle(.white.opacity(0.45))
                                if brew.running.contains(u.id) { ProgressView().controlSize(.small) } else {
                                    Button("Обновить") { brew.upgrade([u]) }.buttonStyle(PillButtonStyle())
                                }
                            }
                            .padding(.horizontal, 16).padding(.vertical, 8)
                        }
                        if !brew.log.isEmpty {
                            DisclosureGroup("Журнал Homebrew") {
                                Text(brew.log).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(16)
                        }
                    }
                }
            }
        }
        .onAppear { if brew.checkedAt == nil { brew.check() } }
    }
}

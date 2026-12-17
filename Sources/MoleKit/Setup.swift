import SwiftUI
import AppKit

/// What Mole GUI needs on a fresh Mac and how it gets it, without the user typing commands:
/// Homebrew (official .pkg from Homebrew's GitHub release on Apple Silicon, the official script in Terminal
/// on Intel), then `brew install mole` inside the app. The administrator password is asked by macOS
/// (Installer) or by the script in Terminal, never by this app.
enum Setup {
    static let brewCandidates = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
    static let releaseAPI = URL(string: "https://api.github.com/repos/Homebrew/brew/releases/latest")!
    static let releasePrefix = "https://github.com/Homebrew/brew/releases/download/"

    static func brewPath() -> String? {
        brewCandidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Homebrew's .pkg supports Apple Silicon only. True also for an Intel build running under Rosetta.
    static var isAppleSilicon: Bool {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0 && value == 1
    }

    /// Apple's Command Line Tools: needed only when Homebrew has to build Mole from source
    /// (no ready-made bottle for this macOS).
    static func hasTools() -> Bool {
        FileManager.default.fileExists(atPath: "/Library/Developer/CommandLineTools/usr/bin/clang")
            || FileManager.default.fileExists(atPath: "/Applications/Xcode.app/Contents/Developer")
    }

    /// The .pkg asset of Homebrew's latest release, only if it lives under Homebrew's own release downloads.
    static func pkgAsset(fromRelease data: Data) -> (name: String, url: URL)? {
        struct Release: Decodable {
            struct Asset: Decodable { let name: String; let browser_download_url: String }
            let assets: [Asset]
        }
        guard let release = try? JSONDecoder().decode(Release.self, from: data),
              let asset = release.assets.first(where: { $0.name.hasSuffix(".pkg") }),
              asset.browser_download_url.hasPrefix(releasePrefix),
              let url = URL(string: asset.browser_download_url) else { return nil }
        return (asset.name, url)
    }

    /// `pkgutil --check-signature` must show an Apple-issued Developer ID Installer certificate.
    static func signatureLooksValid(_ pkgutilOutput: String) -> Bool {
        pkgutilOutput.contains("signed by a developer certificate issued by Apple for distribution")
            && pkgutilOutput.contains("Developer ID Installer:")
    }

    /// Homebrew says it needs Apple's developer tools to build Mole here.
    static func needsTools(_ log: String) -> Bool {
        let l = log.lowercased()
        return l.contains("xcode-select --install") || l.contains("command line tools")
    }

    static func run(_ exe: String, _ args: [String]) -> (status: Int32, output: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return (127, "") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return (p.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}

@MainActor
final class SetupModel: ObservableObject {
    enum Step: Equatable {
        case idle
        case downloading(Double)
        case verifying
        /// macOS Installer or Terminal is open; the app waits for Homebrew to appear.
        case waitingForHomebrew
        case installingMole
        case waitingForTools
        case done
        case failed(String)
    }

    @Published var step: Step = .idle
    @Published var brew = Setup.brewPath()
    @Published var mole = Mole.path
    @Published var log: [String] = []
    /// Developer snapshots: a drawn state, buttons do nothing.
    var demo = false
    var onReady: (@MainActor () -> Void)?
    private var timer: Timer?
    private var download: URLSessionDownloadTask?
    private var job: MoleJob?
    private var triedTools = false

    var busy: Bool {
        switch step {
        case .idle, .done, .failed: return false
        default: return true
        }
    }

    /// Called when the setup screen appears: with Homebrew present, Mole goes in on its own.
    func autoStart() {
        guard !demo, step == .idle, mole == nil, brew != nil else { return }
        installMole()
    }

    func installAll() {
        guard !demo else { return }
        if brew == nil { installHomebrew() } else if mole == nil { installMole() }
    }

    // MARK: Homebrew

    func installHomebrew() {
        log = []
        guard Setup.isAppleSilicon else {
            TerminalLauncher.installHomebrewAndMole()
            say("Открыт Терминал с официальным скриптом Homebrew. Когда он закончит, Mole поставится там же.")
            step = .waitingForHomebrew
            watch()
            return
        }
        step = .downloading(0)
        say("Узнаю последнюю версию Homebrew на github.com/Homebrew/brew…")
        Task {
            do {
                var request = URLRequest(url: Setup.releaseAPI)
                request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                let (data, _) = try await URLSession.shared.data(for: request)
                guard let asset = Setup.pkgAsset(fromRelease: data) else {
                    fail("Не нашёл установщик .pkg в выпуске Homebrew. Можно поставить через Терминал.")
                    return
                }
                startDownload(asset.url, name: asset.name)
            } catch {
                fail("Нет связи с GitHub: \(error.localizedDescription)")
            }
        }
    }

    private func startDownload(_ url: URL, name: String) {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("MoleGUI")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(name)
        say("Скачиваю \(name) с \(url.host ?? "github.com")…")
        let task = URLSession.shared.downloadTask(with: url) { tmp, response, error in
            var failure: String?
            if let tmp, (response as? HTTPURLResponse)?.statusCode == 200 {
                try? FileManager.default.removeItem(at: dest)
                do { try FileManager.default.moveItem(at: tmp, to: dest) } catch { failure = error.localizedDescription }
            } else {
                failure = error?.localizedDescription ?? "ответ сервера \((response as? HTTPURLResponse)?.statusCode ?? 0)"
            }
            DispatchQueue.main.async { MainActor.assumeIsolated { self.downloaded(dest, failure: failure) } }
        }
        download = task
        task.resume()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard let d = self.download, case .downloading = self.step else { return }
                self.step = .downloading(d.progress.fractionCompleted)
            }
        }
    }

    private func downloaded(_ pkg: URL, failure: String?) {
        timer?.invalidate(); timer = nil; download = nil
        if let failure { fail("Не удалось скачать Homebrew: \(failure)"); return }
        step = .verifying
        say("Проверяю подпись установщика…")
        Task.detached {
            let sig = Setup.run("/usr/sbin/pkgutil", ["--check-signature", pkg.path])
            let gate = Setup.run("/usr/sbin/spctl", ["--assess", "--type", "install", pkg.path])
            let ok = sig.status == 0 && Setup.signatureLooksValid(sig.output) && gate.status == 0
            let signer = sig.output.split(separator: "\n").first { $0.contains("Developer ID Installer:") }
                .map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            await MainActor.run {
                guard ok else {
                    try? FileManager.default.removeItem(at: pkg)
                    self.fail("Подпись установщика не прошла проверку macOS. Он удалён и не открывался.")
                    return
                }
                self.say("Подпись в порядке: \(signer). Открываю установщик macOS.")
                NSWorkspace.shared.open(pkg)
                self.step = .waitingForHomebrew
                self.watch(removing: pkg)
            }
        }
    }

    /// Waits for Homebrew (after the Installer or the Terminal script), then installs Mole.
    private func watch(removing pkg: URL? = nil) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            MainActor.assumeIsolated {
                self.brew = Setup.brewPath()
                self.mole = Mole.path
                if self.mole != nil { self.finish(); return }
                guard self.brew != nil, self.step == .waitingForHomebrew else { return }
                self.timer?.invalidate(); self.timer = nil
                if let pkg { try? FileManager.default.removeItem(at: pkg) }
                self.say("Homebrew установлен.")
                if Setup.isAppleSilicon { self.installMole() } else { self.waitForMoleFromTerminal() }
            }
        }
    }

    /// Intel: the Terminal script installs Mole right after Homebrew; just wait for it.
    private func waitForMoleFromTerminal() {
        step = .installingMole
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            MainActor.assumeIsolated {
                self.mole = Mole.path
                if self.mole != nil { self.finish() }
            }
        }
    }

    // MARK: Mole

    func installMole() {
        guard let brew = Setup.brewPath() else { installHomebrew(); return }
        self.brew = brew
        step = .installingMole
        say("brew install mole")
        let job = MoleJob(args: ["install", "mole"], executable: brew,
                          extraEnvironment: ["NONINTERACTIVE": "1", "HOMEBREW_NO_ENV_HINTS": "1"]) { [weak self] line in
            self?.say(line)
        }
        self.job = job
        Task {
            let out = await job.run()
            self.job = nil
            self.mole = Mole.path
            if self.mole != nil { self.finish(); return }
            let text = out.stdout + "\n" + out.stderr
            out.stderr.split(separator: "\n").suffix(6).forEach { self.say(String($0)) }
            if Setup.needsTools(text) && !self.triedTools && !Setup.hasTools() {
                self.installTools()
            } else {
                self.fail("Homebrew не смог поставить Mole. Подробности — в журнале ниже.")
            }
        }
    }

    // MARK: Apple developer tools

    /// Apple's own dialog «Установить инструменты разработчика»; Mole is retried when they appear.
    func installTools() {
        triedTools = true
        step = .waitingForTools
        say("Для этой macOS Mole собирается из исходников: нужны инструменты Apple. Открываю их установщик.")
        _ = Setup.run("/usr/bin/xcode-select", ["--install"])
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard Setup.hasTools() else { return }
                self.timer?.invalidate(); self.timer = nil
                self.say("Инструменты Apple установлены.")
                self.installMole()
            }
        }
    }

    func cancel() {
        timer?.invalidate(); timer = nil
        download?.cancel(); download = nil
        job?.cancel(); job = nil
        step = .idle
    }

    private func finish() {
        timer?.invalidate(); timer = nil
        step = .done
        say("Mole установлен: \(Mole.path ?? "")")
        onReady?()
    }

    private func fail(_ text: String) {
        timer?.invalidate(); timer = nil
        say(text)
        step = .failed(text)
    }

    private func say(_ line: String) {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        log.append(t)
        if log.count > 400 { log.removeFirst(log.count - 400) }
    }
}

/// Shown instead of the app while Mole is missing: two steps, one button, the log on request.
struct SetupView: View {
    @ObservedObject var model: SetupModel

    var body: some View {
        // In a scroll view: wrapped text must not make the window taller than the screen (scripts/ui_check.sh).
        ScrollView {
            content
                .frame(maxWidth: 620)
                .padding(.horizontal, 32).padding(.top, 90).padding(.bottom, 32)
                .frame(maxWidth: .infinity)
        }
        .foregroundStyle(Theme.text)
        .onAppear { model.autoStart() }
    }

    var content: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Подготовка Mole GUI").font(.system(size: 26, weight: .bold))
                Text("Для очистки нужен Mole — бесплатная программа из Homebrew. Показатели в строке меню работают и без него.")
                    .font(.system(size: 13)).foregroundStyle(Theme.secondary)
            }
            Card(padding: 8) {
                VStack(spacing: 0) {
                    row(symbol: "shippingbox", title: "Homebrew", note: brewNote, state: brewState)
                    row(symbol: "sparkles", title: "Mole", note: moleNote, state: moleState)
                        .overlay(alignment: .top) { Theme.line.frame(height: 1) }
                    if model.step == .waitingForTools {
                        row(symbol: "hammer", title: "Инструменты Apple для разработчиков",
                            note: "Нажмите «Установить» в окне macOS. Потом Mole поставится сам.", state: .working)
                            .overlay(alignment: .top) { Theme.line.frame(height: 1) }
                    }
                }
            }
            HStack(spacing: 12) {
                if model.step == .done {
                    Label("Всё готово", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.ok)
                        .font(.system(size: 15, weight: .semibold))
                } else if model.busy {
                    ProgressView().controlSize(.small)
                    Text(loc: statusText).font(.system(size: 13)).foregroundStyle(Theme.secondary)
                    Spacer()
                    Button("Остановить") { model.cancel() }.buttonStyle(PillButtonStyle())
                } else {
                    Button(model.step == .idle ? "Установить всё" : "Попробовать ещё раз") { model.installAll() }
                        .buttonStyle(PillButtonStyle(tint: Screen.overview.tint, prominent: true, large: true))
                    if !Setup.isAppleSilicon || model.brew != nil {
                        Button("В Терминале") {
                            if model.brew == nil { TerminalLauncher.installHomebrewAndMole() } else { TerminalLauncher.installMole() }
                        }
                        .buttonStyle(PillButtonStyle())
                        .help("То же самое, но командами в Терминале")
                    }
                }
            }
            if case .failed(let text) = model.step { Banner(text, symbol: "exclamationmark.triangle", tint: Theme.warning) }
            Text("Пароль администратора, если он нужен, спрашивает сама macOS в окне установщика. Mole GUI его не видит и не хранит. Скачивается только официальный установщик Homebrew с github.com/Homebrew/brew, и перед открытием проверяется его подпись.")
                .font(.system(size: 12)).foregroundStyle(Theme.tertiary).fixedSize(horizontal: false, vertical: true)
            if !model.log.isEmpty {
                MoreInfo(text: Text(verbatim: model.log.suffix(60).joined(separator: "\n")), title: "Журнал установки")
                    .font(.system(size: 11, design: .monospaced))
            }
        }
    }

    enum RowState { case ready, working, waiting, missing }

    var brewState: RowState {
        if model.brew != nil { return .ready }
        switch model.step {
        case .downloading, .verifying, .waitingForHomebrew: return .working
        default: return .missing
        }
    }

    var moleState: RowState {
        if model.mole != nil { return .ready }
        if model.step == .installingMole || model.step == .waitingForTools { return .working }
        return model.brew == nil ? .waiting : .missing
    }

    var brewNote: String {
        if let b = model.brew { return "Установлен: \((b as NSString).deletingLastPathComponent.replacingOccurrences(of: "/bin", with: ""))" }
        switch model.step {
        case .downloading(let f): return "Скачивается официальный установщик… \(Int(f * 100)) %"
        case .verifying: return "Проверяется подпись установщика…"
        case .waitingForHomebrew:
            return Setup.isAppleSilicon ? "Пройдите шаги в окне установщика macOS: он спросит пароль сам."
                                        : "Идёт установка в Терминале: пароль вводится там."
        default: return "Менеджер программ для macOS. Ставится официальным установщиком."
        }
    }

    var moleNote: String {
        if model.mole != nil { return "Установлен" }
        if model.step == .installingMole { return model.log.last ?? "Устанавливается командой brew install mole…" }
        return model.brew == nil ? "Поставится сразу после Homebrew, пароль не нужен." : "Команда brew install mole, пароль не нужен."
    }

    var statusText: String {
        switch model.step {
        case .downloading: return "Скачиваю Homebrew…"
        case .verifying: return "Проверяю подпись…"
        case .waitingForHomebrew: return "Жду, пока установится Homebrew…"
        case .installingMole: return "Ставлю Mole…"
        case .waitingForTools: return "Жду инструменты Apple…"
        default: return ""
        }
    }

    func row(symbol: String, title: String, note: String, state: RowState) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.system(size: 16)).foregroundStyle(Theme.tertiary).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(loc: title).font(.system(size: 14, weight: .semibold))
                Text(loc: note).font(.system(size: 12)).foregroundStyle(Theme.secondary).lineLimit(2)
            }
            Spacer(minLength: 12)
            switch state {
            case .ready: Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.ok).font(.system(size: 18))
            case .working: ProgressView().controlSize(.small)
            case .waiting: Image(systemName: "circle.dotted").foregroundStyle(Theme.tertiary).font(.system(size: 18))
            case .missing: Image(systemName: "circle").foregroundStyle(Theme.tertiary).font(.system(size: 18))
            }
        }
        .padding(.horizontal, 12).frame(minHeight: 60)
        .accessibilityElement(children: .combine)
    }
}

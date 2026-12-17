import Foundation

/// Finds the Homebrew `mo` binary and runs it without a terminal.
/// Without a terminal Mole never asks for a password: clean stays user-level,
/// uninstall refuses to confirm (that part goes through Terminal.app).
enum Mole {
    static let candidates = ["/opt/homebrew/bin/mo", "/usr/local/bin/mo"]

    static var path: String? {
        candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        let home = NSHomeDirectory()
        // Mole cleans npm, uv, pip, gh and Homebrew caches through their own tools,
        // so it needs the same PATH a Terminal session has.
        let dirs = [
            "/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin",
            "\(home)/.local/bin", "\(home)/.cargo/bin", "\(home)/Library/pnpm",
            "/usr/bin", "/bin", "/usr/sbin", "/sbin",
        ]
        let existing = (env["PATH"] ?? "").split(separator: ":").map(String.init)
        var seen = Set<String>()
        env["PATH"] = (dirs + existing).filter { seen.insert($0).inserted }.joined(separator: ":")
        env["TERM"] = "dumb"
        env["NO_COLOR"] = "1"
        env["LANG"] = "en_US.UTF-8"
        env.removeValue(forKey: "SUDO_ASKPASS")
        return env
    }

    struct Output {
        let status: Int32
        let stdout: String
        let stderr: String
        var ok: Bool { status == 0 }
    }

    static func version() async -> String? {
        let out = await MoleJob(args: ["--version"]).run()
        return out.stdout.split(separator: "\n").first { $0.hasPrefix("Mole version") }
            .map { $0.replacingOccurrences(of: "Mole version ", with: "") }
    }
}

/// One run of `mo`. Collects stdout/stderr, optionally streams stdout lines,
/// and can be stopped (SIGINT first, so Mole runs its own cleanup traps).
final class MoleJob: @unchecked Sendable {
    private static let registryLock = NSLock()
    /// Guarded by registryLock.
    nonisolated(unsafe) private static var running: [ObjectIdentifier: Process] = [:]

    /// Stops every running `mo` (used when the app quits) and waits for them to exit,
    /// so a cleanup never continues after its temporary exclusions are restored.
    static func stopAll(timeout: TimeInterval = 8) {
        registryLock.lock(); let procs = Array(running.values); registryLock.unlock()
        procs.filter(\.isRunning).forEach { $0.interrupt() }
        let deadline = Date().addingTimeInterval(timeout)
        while procs.contains(where: \.isRunning) && Date() < deadline { usleep(100_000) }
        procs.filter(\.isRunning).forEach { $0.terminate() }
        usleep(300_000)
    }

    let args: [String]
    /// Another program than `mo` (Homebrew for the setup); nil runs Mole.
    let executable: String?
    let extraEnvironment: [String: String]
    /// Called on the main thread with each line of output.
    private let onLine: (@MainActor @Sendable (String) -> Void)?
    private var process: Process?
    private let lock = NSLock()
    private var cancelled = false

    init(args: [String], executable: String? = nil, extraEnvironment: [String: String] = [:],
         onLine: (@MainActor @Sendable (String) -> Void)? = nil) {
        self.args = args
        self.executable = executable
        self.extraEnvironment = extraEnvironment
        self.onLine = onLine
    }

    func cancel() {
        lock.lock(); cancelled = true; let p = process; lock.unlock()
        guard let p, p.isRunning else { return }
        p.interrupt()
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) {
            if p.isRunning { p.terminate() }
        }
    }

    var wasCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }

    func run() async -> Mole.Output {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                cont.resume(returning: self.runBlocking())
            }
        }
    }

    private func runBlocking() -> Mole.Output {
        guard let exe = executable ?? Mole.path else {
            return .init(status: 127, stdout: "", stderr: "Mole не найден. Установите: brew install mole")
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        p.environment = Mole.environment.merging(extraEnvironment) { $1 }
        p.currentDirectoryURL = URL(fileURLWithPath: NSHomeDirectory())
        p.standardInput = FileHandle.nullDevice
        let outPipe = Pipe(), errPipe = Pipe()
        p.standardOutput = outPipe
        p.standardError = errPipe

        lock.lock()
        if cancelled { lock.unlock(); return .init(status: 130, stdout: "", stderr: "") }
        process = p
        lock.unlock()

        do { try p.run() } catch {
            return .init(status: 126, stdout: "", stderr: error.localizedDescription)
        }
        let key = ObjectIdentifier(self)
        Self.registryLock.lock(); Self.running[key] = p; Self.registryLock.unlock()
        defer { Self.registryLock.lock(); Self.running[key] = nil; Self.registryLock.unlock() }

        // stderr is read on another thread; the group makes the result visible here after wait().
        final class Box: @unchecked Sendable { var data = Data() }
        let err = Box()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            err.data = errPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        var outData = Data()
        var pending = Data()
        let handle = outPipe.fileHandleForReading
        while true {
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            outData.append(chunk)
            guard let onLine else { continue }
            pending.append(chunk)
            while let nl = pending.firstIndex(of: 0x0A) {
                let lineData = pending[pending.startIndex..<nl]
                pending = Data(pending[pending.index(after: nl)...])
                let line = Ansi.strip(String(decoding: lineData, as: UTF8.self))
                DispatchQueue.main.async { MainActor.assumeIsolated { onLine(line) } }   // in order, unlike separate Tasks
            }
        }
        if let onLine, !pending.isEmpty {
            let line = Ansi.strip(String(decoding: pending, as: UTF8.self))
            DispatchQueue.main.async { MainActor.assumeIsolated { onLine(line) } }   // in order, unlike separate Tasks
        }
        group.wait()
        p.waitUntilExit()
        return .init(status: p.terminationStatus,
                     stdout: String(decoding: outData, as: UTF8.self),
                     stderr: String(decoding: err.data, as: UTF8.self))
    }
}

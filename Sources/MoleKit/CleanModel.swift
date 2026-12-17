import Foundation
import SwiftUI

enum CheckState { case on, off, mixed }

struct CleanResult {
    var removedText: String?
    var itemsText: String?
    var freeBefore: Int64
    var freeAfter: Int64
    var duration: TimeInterval
    var exitCode: Int32
    var cancelled: Bool
    var log: [String]
    var issues: [String]
    var deferred: [String]
}

@MainActor
final class CleanModel: ObservableObject {
    enum Phase: Equatable { case idle, scanning, preview, verifying, cleaning, done, failed(String) }

    @Published var phase: Phase = .idle
    @Published var scan: ScanResult?
    @Published var excluded: Set<String> = [] { didSet { recompute() } }
    @Published private(set) var effectiveExcluded: Set<String> = []
    @Published private(set) var selectedBytes: Int64 = 0
    @Published private(set) var totalBytes: Int64 = 0
    @Published private(set) var selectedCount = 0
    @Published var selectedCategory: String?
    @Published var progressLines: [String] = []
    @Published var sectionsSeen = 0
    @Published var result: CleanResult?
    @Published var lastSummary: (bytes: Int64, date: Date)? = CleanParser.lastLedgerSummary() {
        didSet { lastParts = lastSummary == nil ? [] : CleanParser.lastLedgerParts() }
    }
    /// The last preview by section (for the Overview and the Cleanup start screen).
    @Published var lastParts: [(name: String, bytes: Int64)] = CleanParser.lastLedgerParts()
    @Published var startedAt = Date()
    @Published var showConfirm = false

    /// Mole's progress line in Russian: "➤ User essentials" → "➤ Кэши, журналы и Корзина".
    static func russianLine(_ line: String) -> String {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("➤ ") { return "➤ " + RU.section(String(t.dropFirst(2))).title }
        guard let first = t.first, "○✓◎⊙".contains(first) else { return t }
        let (label, detail) = CleanParser.splitRow(String(t.dropFirst()).trimmingCharacters(in: .whitespaces))
        return "\(first) \(RU.label(label))" + (detail.isEmpty ? "" : " · " + RU.detail(detail))
    }

    private var job: MoleJob?
    private var expectedSections = 16

    static let freshness: TimeInterval = 20 * 60

    var isFresh: Bool { scan.map { Date().timeIntervalSince($0.date) < Self.freshness } ?? false }
    var busy: Bool { phase == .scanning || phase == .verifying || phase == .cleaning }
    var progress: Double { min(Double(sectionsSeen) / Double(max(expectedSections, 1)), 0.97) }

    // MARK: Scan (dry run)

    /// Set by a quiet background preview: the screen keeps showing the old result until the new one is ready.
    @Published private(set) var quietScanning = false

    func startScan(quiet: Bool = false) {
        guard !busy else { return }
        if quietScanning {
            // The button while a quiet preview runs: show that run instead of starting a second one.
            if !quiet { phase = .scanning; startedAt = Date(); progressLines = []; sectionsSeen = 0 }
            return
        }
        if quiet {
            quietScanning = true
        } else {
            phase = .scanning
        }
        progressLines = []
        sectionsSeen = 0
        startedAt = Date()
        _ = try? Whitelist.ensureProtected()
        let job = MoleJob(args: ["clean", "--dry-run"]) { [weak self] line in
            if self?.phase == .scanning { self?.onLine(line) }
        }
        self.job = job
        Task {
            let out = await job.run()
            self.job = nil
            self.quietScanning = false
            let shown = self.phase == .scanning
            if job.wasCancelled { if shown { self.phase = self.scan == nil ? .idle : .preview }; return }
            guard out.ok || out.stdout.contains("Dry run complete") else {
                if shown { self.phase = .failed(out.stderr.isEmpty ? "Mole завершился с кодом \(out.status)" : out.stderr) }
                return
            }
            // The user started choosing while the quiet preview ran: keep what is on screen.
            if !shown && (self.busy || !self.excluded.isEmpty || self.showConfirm) {
                self.lastSummary = CleanParser.lastLedgerSummary()
                return
            }
            let ledger = (try? String(contentsOfFile: NSHomeDirectory() + "/.config/mole/clean-list.txt", encoding: .utf8)) ?? ""
            var parsed = CleanParser.parse(stdout: out.stdout, ledger: ledger)
            parsed.date = Date()
            self.expectedSections = max(parsed.categories.count, 8)
            self.scan = parsed
            self.excluded = []
            self.selectedCategory = parsed.categories.first { $0.hasWork && !$0.isHintOnly }?.id
            self.lastSummary = CleanParser.lastLedgerSummary()
            self.phase = .preview
        }
    }

    private var cancelRequested = false
    func cancel() { cancelRequested = true; job?.cancel() }

    private func onLine(_ line: String) {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        if t.hasPrefix("➤ ") { sectionsSeen += 1 }
        progressLines.append(t)
        if progressLines.count > 400 { progressLines.removeFirst(progressLines.count - 400) }
    }

    // MARK: Selection

    var allItems: [CleanItem] { scan?.categories.flatMap { $0.groups.flatMap(\.items) } ?? [] }

    func isProtected(_ path: String) -> Bool { Protection.isProtected(path) }

    func isIncluded(_ item: CleanItem) -> Bool { !effectiveExcluded.contains(item.path) }

    func groupIncluded(_ g: CleanGroup) -> Bool {
        if let root = g.toolRoot { return !rootExcluded(root) }
        return g.items.contains { isIncluded($0) }
    }

    func rootExcluded(_ root: String) -> Bool {
        Protection.isProtected(root) || excluded.contains { Protection.related(root, $0) }
    }

    func state(_ g: CleanGroup) -> CheckState {
        if let root = g.toolRoot { return rootExcluded(root) ? .off : .on }
        let on = g.items.filter { isIncluded($0) }.count
        return on == 0 ? .off : (on == g.items.count ? .on : .mixed)
    }

    func state(_ c: CleanCategory) -> CheckState {
        let states = c.groups.map { state($0) }
        if states.isEmpty { return .off }
        if states.allSatisfy({ $0 == .on }) { return .on }
        if states.allSatisfy({ $0 == .off }) { return .off }
        return .mixed
    }

    /// «Всегда защищать»: into the permanent whitelist, and out of this run.
    func protectForever(_ paths: [String]) {
        Protection.protect(paths)
        excluded = excluded.union(paths)
    }

    func toggle(_ item: CleanItem) {
        guard !Protection.isProtected(item.path) else { return }
        if excluded.contains(item.path) { excluded.remove(item.path) }
        else if isIncluded(item) { excluded.insert(item.path) }
        else { excluded = excluded.filter { !Protection.related(item.path, $0) } }
    }

    func setGroup(_ g: CleanGroup, on: Bool) {
        var ex = excluded
        let paths = g.toolRoot.map { [$0] } ?? g.items.map(\.path)
        if on {
            ex = ex.filter { e in !paths.contains { Protection.related($0, e) } }
        } else {
            for p in paths where !Protection.isProtected(p) { ex.insert(p) }
        }
        excluded = ex
    }

    func toggle(_ g: CleanGroup) { setGroup(g, on: state(g) != .on) }

    func toggle(_ c: CleanCategory) {
        let on = state(c) != .on
        var ex = excluded
        for g in c.groups {
            let paths = g.toolRoot.map { [$0] } ?? g.items.map(\.path)
            if on { ex = ex.filter { e in !paths.contains { Protection.related($0, e) } } }
            else { for p in paths where !Protection.isProtected(p) { ex.insert(p) } }
        }
        excluded = ex
    }

    func selectAll(_ on: Bool) {
        if on { excluded = [] } else {
            var ex = Set<String>()
            for c in scan?.categories ?? [] {
                for g in c.groups { for p in g.toolRoot.map({ [$0] }) ?? g.items.map(\.path) { ex.insert(p) } }
            }
            excluded = ex
        }
    }

    func bytes(_ g: CleanGroup, selectedOnly: Bool) -> Int64 {
        g.items.reduce(0) { acc, i in
            guard i.countedUnder == nil else { return acc }
            return acc + ((selectedOnly && !isIncluded(i)) ? 0 : i.size)
        }
    }

    func bytes(_ c: CleanCategory, selectedOnly: Bool) -> Int64 {
        c.groups.reduce(0) { $0 + bytes($1, selectedOnly: selectedOnly) }
    }

    private func recompute() {
        var ex = Set<String>()
        var sel: Int64 = 0, total: Int64 = 0, count = 0
        for item in allItems {
            let out = Protection.isProtected(item.path) || excluded.contains { Protection.related(item.path, $0) }
            if out { ex.insert(item.path) }
            if item.countedUnder == nil {
                total += item.size
                if !out { sel += item.size }
            }
            if !out && item.countedUnder == nil { count += 1 }
        }
        effectiveExcluded = ex
        selectedBytes = sel
        totalBytes = total
        selectedCount = count
    }

    /// Paths written to Mole's whitelist for this run: every excluded root plus protected folders.
    var exclusionPaths: [String] {
        Array(excluded).sorted()
    }

    var unexcludablePaths: [String] { exclusionPaths.filter { !Whitelist.canExclude($0) } }

    var trashIncluded: Bool {
        scan?.categories.flatMap(\.groups).contains { $0.toolRoot == Protection.home + "/.Trash" && groupIncluded($0) } ?? false
    }

    var selectedCategoriesSummary: [(String, Int64)] {
        (scan?.categories ?? []).compactMap { c in
            guard !c.isHintOnly, state(c) != .off else { return nil }
            return (c.info.title, bytes(c, selectedOnly: true))
        }
    }

    // MARK: Real cleanup

    /// The real cleanup, in two steps. First the preview runs again with the unchecked paths in Mole's whitelist:
    /// every unchecked path must be gone and nothing unseen may appear (new paths are kept too, then checked once more).
    /// Only then Mole deletes. Any doubt stops the run with nothing deleted.
    func runClean() {
        guard phase == .preview, isFresh, let scan else { return }
        if let problem = CleanSafety.consistencyProblem(scan) {
            phase = .failed("Удаление остановлено: приложение прочитало предпросмотр неточно (\(problem)). Так бывает после обновления Mole. Ничего не удалено.")
            return
        }
        let paths = exclusionPaths
        guard unexcludablePaths.isEmpty else {
            phase = .failed("Некоторые снятые галочки Mole не может учесть: \(unexcludablePaths.joined(separator: ", "))")
            return
        }
        do { try Whitelist.applyTemporary(paths) } catch {
            phase = .failed("Не удалось записать белый список Mole: \(error.localizedDescription)")
            return
        }
        phase = .verifying
        cancelRequested = false
        progressLines = []
        sectionsSeen = 0
        startedAt = Date()
        let shown = Set(allItems.map(\.path))
        var excludedNow = Set(paths)
        Task {
            var check = CleanSafety.Check(leaked: [], unseen: [])
            for attempt in 0..<2 {
                let recheckResult = await CleanSafety.previewPaths()
                if self.cancelRequested {
                    Whitelist.restore()
                    self.phase = .preview
                    return
                }
                guard let recheck = recheckResult else {
                    Whitelist.restore()
                    self.phase = .failed("Не удалось перепроверить список перед удалением. Ничего не удалено.")
                    return
                }
                check = CleanSafety.verify(recheck: recheck, shown: shown, excluded: excludedNow)
                if check.ok || !check.leaked.isEmpty || attempt == 1 { break }
                // Paths that appeared after the preview stay untouched: only what you saw is deleted.
                guard check.unseen.allSatisfy(Whitelist.canExclude), (try? Whitelist.applyTemporary(check.unseen)) != nil else { break }
                excludedNow.formUnion(check.unseen)
            }
            guard check.ok else {
                Whitelist.restore()
                if !check.leaked.isEmpty {
                    self.phase = .failed("Удаление остановлено: Mole всё равно удалил бы то, что вы сняли: \(check.leaked.prefix(5).map(Fmt.shortPath).joined(separator: ", ")). Ничего не удалено.")
                } else {
                    self.phase = .failed("Список изменился с момента предпросмотра (\(Fmt.items(check.unseen.count)) новых). Ничего не удалено — проверьте заново.")
                }
                return
            }
            self.startRealClean()
        }
    }

    private func startRealClean() {
        phase = .cleaning
        progressLines = []
        sectionsSeen = 0
        startedAt = Date()
        let freeBefore = Disk.free()
        let job = MoleJob(args: ["clean"]) { [weak self] line in self?.onLine(line) }
        self.job = job
        Task {
            let out = await job.run()
            Whitelist.restore()
            self.job = nil
            var removed: String?, items: String?
            var issues: [String] = []
            for raw in out.stdout.components(separatedBy: "\n") {
                let t = Ansi.strip(raw).trimmingCharacters(in: .whitespaces)
                if t.hasPrefix("Removed:") {
                    let parts = t.dropFirst("Removed:".count).components(separatedBy: "·")
                    removed = parts.first?.trimmingCharacters(in: .whitespaces)
                    if parts.count > 1 { items = parts[1].trimmingCharacters(in: .whitespaces) }
                }
                if t.hasPrefix("◎") || t.hasPrefix("☻") || t.contains("stopped (") || t.contains("failed") {
                    issues.append(String(t.drop { "◎☻ ".contains($0) }))
                }
            }
            var deferred: [String] = []
            if let line = out.stdout.components(separatedBy: "\n").first(where: { $0.contains("Skipped while") || $0.contains("Skipped in this") }) {
                deferred = [Ansi.strip(line)]
            }
            self.result = CleanResult(
                removedText: removed, itemsText: items, freeBefore: freeBefore, freeAfter: Disk.free(),
                duration: Date().timeIntervalSince(self.startedAt), exitCode: out.status,
                cancelled: job.wasCancelled,
                log: out.stdout.components(separatedBy: "\n").map { Ansi.strip($0) }.filter { !$0.isEmpty },
                issues: issues, deferred: deferred)
            self.scan = nil
            self.excluded = []
            self.lastSummary = nil
            self.phase = .done
        }
    }

    func reset() {
        phase = scan == nil ? .idle : .preview
        result = nil
    }
}

enum Disk {
    static func free() -> Int64 {
        let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return v?.volumeAvailableCapacityForImportantUsage ?? 0
    }

    static func total() -> Int64 {
        let v = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeTotalCapacityKey])
        return Int64(v?.volumeTotalCapacity ?? 0)
    }
}

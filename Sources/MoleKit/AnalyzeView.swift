import SwiftUI

struct AnalyzeEntry: Codable, Identifiable, Hashable {
    var name: String
    var path: String
    var size: Int64
    var is_dir: Bool?
    var insight: Bool?
    var scan_status: String?
    var last_access: String?
    var id: String { path + (insight == true ? "#i" : "") }
}

struct AnalyzeResult: Codable {
    var path: String
    var overview: Bool?
    var scan_status: String?
    var entries: [AnalyzeEntry]?
    var large_files: [AnalyzeEntry]?
    var total_size: Int64?
    var total_files: Int?
}

@MainActor
final class AnalyzeModel: ObservableObject {
    @Published var stack: [AnalyzeResult] = []
    @Published var loadingPath: String?
    @Published var error: String?
    @Published var startedAt = Date()
    @Published var tab: AnalyzeTab = .folders
    @Published var mapMode = false
    @Published var pendingTrash: [String] = []
    @Published var message: String?
    // Large and old files
    @Published var bigFiles: [BigFile] = []
    @Published var bigLoading = false
    @Published var bigProgress = 0
    @Published var bigMinMB = 200
    @Published var onlyOld = false
    @Published var bigSelected: Set<String> = []
    // Duplicates
    @Published var dupes: [DuplicateGroup] = []
    @Published var dupesLoading = false
    @Published var dupesProgress = DupeProgress()
    var dupeStop: StopFlag?
    @Published var dupeSelected: Set<String> = []
    private var job: MoleJob?

    var current: AnalyzeResult? { stack.last }

    /// The last machine-wide overview, kept on this Mac so the start screen is not empty.
    struct Saved: Codable { let date: Date; let result: AnalyzeResult }
    @Published var lastOverview: Saved? = AnalyzeModel.loadOverview()
    static var overviewFile: URL { Whitelist.supportDir.appendingPathComponent("analyze-overview.json") }

    static func loadOverview() -> Saved? {
        guard let data = try? Data(contentsOf: overviewFile) else { return nil }
        return try? JSONDecoder().decode(Saved.self, from: data)
    }

    private func saveOverview(_ r: AnalyzeResult) {
        let saved = Saved(date: Date(), result: r)
        lastOverview = saved
        try? FileManager.default.createDirectory(at: Whitelist.supportDir, withIntermediateDirectories: true)
        try? JSONEncoder().encode(saved).write(to: Self.overviewFile, options: .atomic)
    }

    /// path == nil → Mole's machine-wide overview.
    func open(_ path: String?) {
        job?.cancel()
        loadingPath = path ?? "/"
        error = nil
        startedAt = Date()
        let job = MoleJob(args: ["analyze", "--json"] + (path.map { [$0] } ?? []))
        self.job = job
        Task {
            let out = await job.run()
            guard self.job === job else { return }
            self.job = nil
            self.loadingPath = nil
            if job.wasCancelled { return }
            do {
                let r = try JSONDecoder().decode(AnalyzeResult.self, from: Data(out.stdout.utf8))
                if path == nil { self.stack = [r]; self.saveOverview(r) } else { self.stack.append(r) }
            } catch {
                self.error = out.stderr.isEmpty ? "Mole не смог проанализировать эту папку." : out.stderr
            }
        }
    }

    func back(to index: Int) {
        guard index < stack.count else { return }
        job?.cancel(); loadingPath = nil
        stack.removeSubrange((index + 1)...)
    }

    func cancel() { job?.cancel(); job = nil; loadingPath = nil }
}

struct AnalyzeView: View {
    @EnvironmentObject var model: AnalyzeModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ScreenHeader(screen: .analyze, subtitle: "Что занимает место. Лишнее можно отправить в Корзину — после подтверждения.") {
                Picker("", selection: $model.tab) {
                    ForEach(AnalyzeTab.allCases) { Text(loc: $0.rawValue).tag($0) }
                }
                .labelsHidden().pickerStyle(.segmented).frame(width: 340)
            }
            if let m = model.message {
                Banner(m)
            }
            switch model.tab {
            case .folders: folders
            case .big: BigFilesTab()
            case .dupes: DuplicatesTab()
            }
        }
        .padding(.horizontal, 28).padding(.top, 28).padding(.bottom, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .alert("Переместить в Корзину?", isPresented: Binding(get: { !model.pendingTrash.isEmpty }, set: { if !$0 { model.pendingTrash = [] } })) {
            Button("В Корзину", role: .destructive) { model.trashPending() }
            Button("Отмена", role: .cancel) { model.pendingTrash = [] }
        } message: {
            Text(model.pendingTrash.prefix(5).map { Fmt.shortPath($0) }.joined(separator: "\n")
                 + (model.pendingTrash.count > 5 ? "\n…и ещё \(model.pendingTrash.count - 5)" : "")
                 + "\n\nВернуть можно из Корзины.")
        }
    }

    @ViewBuilder var folders: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.stack.isEmpty && model.loadingPath == nil {
                start
            } else {
                breadcrumbs
                if let loading = model.loadingPath {
                    loadingView(loading)
                } else if let r = model.current {
                    result(r)
                }
                if let e = model.error { Text(e).foregroundStyle(Theme.warning) }
            }
        }
    }

    var start: some View {
        ScrollView {
            HStack(alignment: .top, spacing: Theme.gap) {
                lastOverviewCard
                VStack(spacing: 12) {
                    startCard
                    Card(padding: 16) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Посмотреть одну папку").font(.system(size: 13, weight: .semibold))
                            Button("Папка «Загрузки»") { model.open(NSHomeDirectory() + "/Downloads") }.buttonStyle(PillButtonStyle())
                            Button("Домашняя папка") { model.open(NSHomeDirectory()) }.buttonStyle(PillButtonStyle())
                            Button("Выбрать папку…") { choose() }.buttonStyle(PillButtonStyle())
                        }
                    }
                }
                .frame(width: 300)
            }
        }
    }

    var startCard: some View {
        let free = Disk.free(), total = Disk.total()
        let used = max(total - free, 0)
        return Card(padding: 20) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Занято на диске").foregroundStyle(Theme.secondary)
                Text(Fmt.bytes(used)).font(.system(size: 30, weight: .bold)).monospacedDigit().foregroundStyle(Theme.strong)
                Bar(fraction: total > 0 ? Double(used) / Double(total) : 0, tint: Screen.analyze.tint, height: 6)
                Text("из \(Fmt.bytes(total)), свободно \(Fmt.bytes(free))").font(.system(size: 12)).foregroundStyle(Theme.tertiary)
                Button { model.open(nil) } label: { Text("Анализировать диск").frame(maxWidth: .infinity) }
                    .buttonStyle(PillButtonStyle(tint: Screen.analyze.tint, prominent: true, large: true))
                    .padding(.top, 4)
                Text("Около 20 секунд. Только подсчёт: ничего не удаляется.")
                    .font(.system(size: 12)).foregroundStyle(Theme.tertiary)
            }
        }
    }

    /// The biggest places from the last overview; a click opens that folder.
    var lastOverviewCard: some View {
        let entries = (model.lastOverview?.result.entries ?? []).filter { $0.insight != true && $0.size > 0 }
            .sorted { $0.size > $1.size }.prefix(9)
        let top = entries.first?.size ?? 1
        return Card(padding: 8) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 2) {
                    if let saved = model.lastOverview {
                        Text("Больше всего места занимают").font(.system(size: 15, weight: .semibold))
                        Text("прошлый анализ: \(saved.date.formatted(date: .abbreviated, time: .shortened)) · нажмите строку, чтобы открыть папку")
                            .font(.system(size: 13)).foregroundStyle(Theme.tertiary)
                    } else {
                        Text("Диск ещё не анализировали").font(.system(size: 15, weight: .semibold))
                        Text("Нажмите «Анализировать диск»: Mole посчитает размер программ, домашней папки и библиотек и подскажет, где лежат крупные кэши.")
                            .font(.system(size: 13)).foregroundStyle(Theme.secondary)
                    }
                }
                .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 10)
                ForEach(Array(entries)) { e in
                    Button { if e.is_dir != false { model.open(e.path) } else { revealInFinder(e.path) } } label: {
                        HStack(spacing: 14) {
                            Image(systemName: e.is_dir == false ? "doc" : "folder").font(.system(size: 14))
                                .foregroundStyle(Theme.tertiary).frame(width: 20)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(e.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                Text(Fmt.shortPath(e.path)).font(.system(size: 12)).foregroundStyle(Theme.tertiary).lineLimit(1)
                            }
                            Spacer(minLength: 12)
                            Bar(fraction: Double(e.size) / Double(max(top, 1)), tint: Screen.analyze.tint, height: 4).frame(width: 110)
                            Text(Fmt.bytes(e.size)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                                .frame(width: 76, alignment: .trailing)
                        }
                        .padding(.horizontal, 12).frame(minHeight: 48)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .overlay(alignment: .top) { Theme.line.frame(height: 1) }
                }
            }
        }
    }

    func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Анализировать"
        if panel.runModal() == .OK, let url = panel.url { model.open(url.path) }
    }

    var breadcrumbs: some View {
        HStack(spacing: 6) {
            ForEach(Array(model.stack.enumerated()), id: \.offset) { i, r in
                Button(title(of: r)) { model.back(to: i) }.buttonStyle(PillButtonStyle(prominent: i == model.stack.count - 1 && model.loadingPath == nil))
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.tertiary)
            }
            if let loading = model.loadingPath { Text(Fmt.shortPath(loading)).foregroundStyle(Theme.secondary) }
            Spacer()
            Button("Выбрать папку…") { choose() }.buttonStyle(PillButtonStyle())
            Button("Весь диск") { model.open(nil) }.buttonStyle(PillButtonStyle())
        }
    }

    func title(of r: AnalyzeResult) -> String {
        r.overview == true ? "Весь Mac" : (URL(fileURLWithPath: r.path).lastPathComponent.isEmpty ? r.path : URL(fileURLWithPath: r.path).lastPathComponent)
    }

    func loadingView(_ path: String) -> some View {
        VStack(spacing: 14) {
            Spacer()
            ProgressView().controlSize(.large).tint(Theme.secondary)
            Text("Mole считает размер: \(Fmt.shortPath(path))").font(.headline)
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Text(Fmt.time(Date().timeIntervalSince(model.startedAt))).foregroundStyle(Theme.secondary)
            }
            Button("Остановить") { model.cancel() }.buttonStyle(PillButtonStyle())
            Spacer()
        }.frame(maxWidth: .infinity)
    }

    func result(_ r: AnalyzeResult) -> some View {
        let entries = (r.entries ?? []).filter { $0.insight != true }
        let insights = (r.entries ?? []).filter { $0.insight == true }
        let maxSize = max(entries.map(\.size).max() ?? 1, 1)
        return HStack(alignment: .top, spacing: 14) {
            Card(padding: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text(r.overview == true ? "Весь Mac" : Fmt.shortPath(r.path)).font(.headline)
                        Spacer()
                        Text("Всего \(Fmt.bytes(r.total_size ?? 0))\(r.total_files.map { " · \(Fmt.plural($0, "файл", "файла", "файлов"))" } ?? "")")
                            .foregroundStyle(Theme.secondary)
                        Picker("", selection: $model.mapMode) {
                            Image(systemName: "list.bullet").tag(false)
                            Image(systemName: "square.grid.3x3.square").tag(true)
                        }
                        .labelsHidden().pickerStyle(.segmented).frame(width: 80).help("Список или карта диска")
                        if r.scan_status == "partial" {
                            Text("частично").font(.caption).padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Capsule().fill(Theme.warning.opacity(0.25))).help("Часть папок macOS не дала прочитать")
                        }
                    }
                    .padding(14)
                    Divider().overlay(Theme.raised)
                    if model.mapMode {
                        DiskMap(entries: entries) { e in
                            if e.is_dir == true { model.open(e.path) } else { revealInFinder(e.path) }
                        }
                        .padding(10)
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(entries) { e in
                                    EntryRow(entry: e, fraction: Double(e.size) / Double(maxSize), total: r.total_size ?? 0,
                                             trash: FileTools.isSafeToTrash(e.path) ? { model.pendingTrash = [e.path] } : nil) {
                                        if e.is_dir == true { model.open(e.path) }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            VStack(spacing: 14) {
                if !insights.isEmpty { insightsCard(insights) }
                if let large = r.large_files, !large.isEmpty { largeCard(large) }
            }
            .frame(width: 330)
        }
    }

    func insightsCard(_ list: [AnalyzeEntry]) -> some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Label("Подсказки Mole", systemImage: "lightbulb.fill").font(.headline).foregroundStyle(Theme.warning)
                ForEach(list) { e in
                    Button { model.open(e.path) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(RU.analyzeName(e.name)).font(.callout.weight(.medium))
                                Text(Fmt.shortPath(e.path)).font(.caption2).foregroundStyle(Theme.tertiary).lineLimit(1)
                            }
                            Spacer()
                            Text(Fmt.bytes(e.size)).font(.callout.monospacedDigit())
                        }
                    }.buttonStyle(.plain)
                }
                Text("Кэши из списка чистит экран «Очистка».").font(.caption).foregroundStyle(Theme.tertiary)
            }
        }
    }

    func largeCard(_ list: [AnalyzeEntry]) -> some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Label("Самые большие файлы", systemImage: "doc.fill").font(.headline).labelStyle(TileLabelStyle(tint: Screen.analyze.tint))
                ForEach(list.prefix(12)) { e in
                    HStack {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: e.path)).resizable().frame(width: 18, height: 18)
                        Text(e.name).font(.caption).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(Fmt.bytes(e.size)).font(.caption.monospacedDigit())
                        Button { revealInFinder(e.path) } label: { Image(systemName: "magnifyingglass").font(.caption) }.accessibilityLabel(Text("Показать в Finder"))
                            .buttonStyle(.plain).help("Показать в Finder")
                        if FileTools.isSafeToTrash(e.path) {
                            Button { model.pendingTrash = [e.path] } label: { Image(systemName: "trash").font(.caption) }.accessibilityLabel(Text("В Корзину"))
                                .buttonStyle(.plain).help("В Корзину")
                        }
                    }
                }
            }
        }
    }
}

struct EntryRow: View {
    let entry: AnalyzeEntry
    let fraction: Double
    let total: Int64
    var trash: (() -> Void)? = nil
    let open: () -> Void
    @UIState private var hover = false

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: entry.path)).resizable().frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(RU.analyzeName(entry.name)).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    if entry.scan_status == "partial" { Image(systemName: "exclamationmark.circle").font(.caption).foregroundStyle(Theme.warning) }
                    Spacer()
                    Text(Fmt.bytes(entry.size)).font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit()
                    Text(total > 0 ? Fmt.percent(Double(entry.size) * 100 / Double(total)) : "")
                        .font(.caption).foregroundStyle(Theme.tertiary).frame(width: 48, alignment: .trailing)
                }
                Bar(fraction: fraction, tint: Screen.analyze.tint, height: 5)
            }
            Button { revealInFinder(entry.path) } label: { Image(systemName: "magnifyingglass") }.accessibilityLabel(Text("Показать в Finder"))
                .buttonStyle(.plain).foregroundStyle(Theme.tertiary).help("Показать в Finder")
            if let trash {
                Button(action: trash) { Image(systemName: "trash") }
                    .buttonStyle(.plain).foregroundStyle(Theme.tertiary).help("В Корзину")
            }
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.tertiary.opacity(entry.is_dir == true ? 1 : 0))
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(hover ? Theme.hover : .clear)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture(perform: open)
    }
}

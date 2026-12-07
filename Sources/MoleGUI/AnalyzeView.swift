import SwiftUI

struct AnalyzeEntry: Decodable, Identifiable, Hashable {
    var name: String
    var path: String
    var size: Int64
    var is_dir: Bool?
    var insight: Bool?
    var scan_status: String?
    var last_access: String?
    var id: String { path + (insight == true ? "#i" : "") }
}

struct AnalyzeResult: Decodable {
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
                if path == nil { self.stack = [r] } else { self.stack.append(r) }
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
            HStack {
                ScreenHeader(screen: .analyze, subtitle: "Что занимает место. Лишнее можно отправить в Корзину — после подтверждения.")
                Picker("", selection: $model.tab) {
                    ForEach(AnalyzeTab.allCases) { Text(loc: $0.rawValue).tag($0) }
                }
                .labelsHidden().pickerStyle(.segmented).frame(width: 340)
            }
            if let m = model.message {
                Label(m, systemImage: "info.circle.fill").padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.1)))
            }
            switch model.tab {
            case .folders: folders
            case .big: BigFilesTab()
            case .dupes: DuplicatesTab()
            }
        }
        .padding(24)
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
                if let e = model.error { Text(e).foregroundStyle(.orange) }
            }
        }
    }

    var start: some View {
        VStack(spacing: 20) {
            Spacer()
            BigRoundButton(title: "Анализировать диск", tint: Screen.analyze.tint) { model.open(nil) }
            Text("Mole посчитает размер программ, домашней папки и библиотек и подскажет, где лежат крупные кэши. Около 20 секунд.")
                .foregroundStyle(.white.opacity(0.65)).multilineTextAlignment(.center).frame(maxWidth: 520)
            HStack {
                Button("Папка «Загрузки»") { model.open(NSHomeDirectory() + "/Downloads") }.buttonStyle(PillButtonStyle())
                Button("Домашняя папка") { model.open(NSHomeDirectory()) }.buttonStyle(PillButtonStyle())
                Button("Выбрать папку…") { choose() }.buttonStyle(PillButtonStyle())
            }
            Spacer()
        }.frame(maxWidth: .infinity)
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
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.white.opacity(0.4))
            }
            if let loading = model.loadingPath { Text(Fmt.shortPath(loading)).foregroundStyle(.white.opacity(0.6)) }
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
            ProgressView().controlSize(.large).tint(.white)
            Text("Mole считает размер: \(Fmt.shortPath(path))").font(.headline)
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Text(Fmt.time(Date().timeIntervalSince(model.startedAt))).foregroundStyle(.white.opacity(0.6))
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
                            .foregroundStyle(.white.opacity(0.65))
                        Picker("", selection: $model.mapMode) {
                            Image(systemName: "list.bullet").tag(false)
                            Image(systemName: "square.grid.3x3.square").tag(true)
                        }
                        .labelsHidden().pickerStyle(.segmented).frame(width: 80).help("Список или карта диска")
                        if r.scan_status == "partial" {
                            Text("частично").font(.caption).padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Capsule().fill(Color.orange.opacity(0.3))).help("Часть папок macOS не дала прочитать")
                        }
                    }
                    .padding(14)
                    Divider().overlay(Color.white.opacity(0.1))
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
                Label("Подсказки Mole", systemImage: "lightbulb.fill").font(.headline).foregroundStyle(.yellow)
                ForEach(list) { e in
                    Button { model.open(e.path) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(RU.analyzeName(e.name)).font(.callout.weight(.medium))
                                Text(Fmt.shortPath(e.path)).font(.caption2).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                            }
                            Spacer()
                            Text(Fmt.bytes(e.size)).font(.callout.monospacedDigit())
                        }
                    }.buttonStyle(.plain)
                }
                Text("Кэши из списка чистит экран «Очистка».").font(.caption).foregroundStyle(.white.opacity(0.5))
            }
        }
    }

    func largeCard(_ list: [AnalyzeEntry]) -> some View {
        Card(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Label("Самые большие файлы", systemImage: "doc.fill").font(.headline).foregroundStyle(Screen.analyze.tint)
                ForEach(list.prefix(12)) { e in
                    HStack {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: e.path)).resizable().frame(width: 18, height: 18)
                        Text(e.name).font(.caption).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(Fmt.bytes(e.size)).font(.caption.monospacedDigit())
                        Button { revealInFinder(e.path) } label: { Image(systemName: "magnifyingglass").font(.caption) }
                            .buttonStyle(.plain).help("Показать в Finder")
                        if FileTools.isSafeToTrash(e.path) {
                            Button { model.pendingTrash = [e.path] } label: { Image(systemName: "trash").font(.caption) }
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
                    if entry.scan_status == "partial" { Image(systemName: "exclamationmark.circle").font(.caption).foregroundStyle(.orange) }
                    Spacer()
                    Text(Fmt.bytes(entry.size)).font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit()
                    Text(total > 0 ? Fmt.percent(Double(entry.size) * 100 / Double(total)) : "")
                        .font(.caption).foregroundStyle(.white.opacity(0.5)).frame(width: 48, alignment: .trailing)
                }
                Bar(fraction: fraction, tint: Screen.analyze.tint, height: 5)
            }
            Button { revealInFinder(entry.path) } label: { Image(systemName: "magnifyingglass") }
                .buttonStyle(.plain).foregroundStyle(.white.opacity(0.5)).help("Показать в Finder")
            if let trash {
                Button(action: trash) { Image(systemName: "trash") }
                    .buttonStyle(.plain).foregroundStyle(.white.opacity(0.5)).help("В Корзину")
            }
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.white.opacity(entry.is_dir == true ? 0.5 : 0))
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(hover ? Color.white.opacity(0.06) : .clear)
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture(perform: open)
    }
}

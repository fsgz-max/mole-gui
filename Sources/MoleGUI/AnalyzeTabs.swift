import SwiftUI

enum AnalyzeTab: String, CaseIterable, Identifiable {
    case folders = "Папки", big = "Большие и старые", dupes = "Дубликаты"
    var id: String { rawValue }
}

extension AnalyzeModel {
    /// Moves confirmed paths to the Trash; refreshes the folder view or lists afterwards.
    func trashPending() {
        let paths = pendingTrash.filter(FileTools.isSafeToTrash)
        pendingTrash = []
        guard !paths.isEmpty else { return }
        Task.detached(priority: .userInitiated) {
            let r = Trash.move(paths, reason: "Mole GUI перемещает файлы в Корзину.")
            await MainActor.run {
                self.message = "В Корзину: \(Fmt.items(r.moved.count))." + (r.failed.isEmpty ? "" : " Не удалось: \(r.failed.count).")
                self.bigFiles.removeAll { r.moved.contains($0.path) }
                self.bigSelected.subtract(r.moved)
                self.dupeSelected.subtract(r.moved)
                self.dupes = self.dupes.compactMap { g in
                    var g = g; g.files.removeAll { r.moved.contains($0.path) }; return g.files.count > 1 ? g : nil
                }
                if let cur = self.current, self.tab == .folders, cur.overview != true {
                    self.stack.removeLast()
                    self.open(cur.path)
                }
            }
        }
    }

    func scanBig() {
        bigLoading = true
        bigProgress = 0
        let min = Int64(bigMinMB) * 1_000_000
        Task.detached(priority: .userInitiated) {
            let list = FileTools.bigFiles(minSize: min) { n in Task { @MainActor in self.bigProgress = n } }
            await MainActor.run { self.bigFiles = list; self.bigSelected = []; self.bigLoading = false }
        }
    }

    var bigShown: [BigFile] { onlyOld ? bigFiles.filter { ($0.ageDays ?? 0) >= 180 } : bigFiles }

    func scanDupes() {
        dupesLoading = true
        dupesProgress = DupeProgress()
        let stop = StopFlag()
        dupeStop = stop
        let h = NSHomeDirectory()
        let roots = ["Downloads", "Documents", "Desktop", "Pictures", "Movies", "Music"].map { h + "/" + $0 }
        Task.detached(priority: .userInitiated) {
            let groups = FileTools.duplicates(in: roots, minSize: 1_000_000, stop: stop) { p in
                Task { @MainActor in self.dupesProgress = p }
            }
            await MainActor.run {
                self.dupesLoading = false
                self.dupeStop = nil
                guard let groups else { return }      // stopped: keep the previous result
                self.dupes = groups
                // Keep the most recently used copy, select the rest.
                self.dupeSelected = Set(groups.flatMap { $0.files.dropFirst().map(\.path) })
            }
        }
    }

    func stopDupes() { dupeStop?.set() }
}

struct BigFilesTab: View {
    @EnvironmentObject var model: AnalyzeModel

    var body: some View {
        Card(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Text("Файлы в домашней папке больше").foregroundStyle(.white.opacity(0.75))
                    Picker("", selection: $model.bigMinMB) {
                        ForEach([50, 100, 200, 500, 1000], id: \.self) { Text("\($0 >= 1000 ? "1 ГБ" : "\($0) МБ")").tag($0) }
                    }
                    .labelsHidden().frame(width: 100)
                    Toggle("только не открывавшиеся полгода", isOn: $model.onlyOld).toggleStyle(.checkbox)
                    Spacer()
                    Button(model.bigFiles.isEmpty ? "Найти" : "Найти заново") { model.scanBig() }
                        .buttonStyle(PillButtonStyle(tint: Screen.analyze.tint, prominent: true)).disabled(model.bigLoading)
                    Button("В Корзину \(Fmt.bytes(model.bigFiles.filter { model.bigSelected.contains($0.path) }.reduce(0) { $0 + $1.size }))") {
                        model.pendingTrash = Array(model.bigSelected)
                    }
                    .buttonStyle(PillButtonStyle(tint: Color(hex: 0xFF6B6B), prominent: true)).disabled(model.bigSelected.isEmpty)
                }
                .padding(14)
                Divider().overlay(Color.white.opacity(0.1))
                if model.bigLoading { Spinner(label: "Просматриваю файлы… \(model.bigProgress)").padding(14) }
                if !model.bigLoading && model.bigFiles.isEmpty {
                    Text("Нажмите «Найти». ~/Library, кэши инструментов и защищённые папки не просматриваются.")
                        .foregroundStyle(.white.opacity(0.6)).padding(14)
                }
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(model.bigShown) { f in fileRow(f) }
                    }
                }
            }
        }
    }

    func fileRow(_ f: BigFile) -> some View {
        let on = model.bigSelected.contains(f.path)
        let safe = FileTools.isSafeToTrash(f.path)
        return HStack(spacing: 12) {
            CheckBox(state: on ? .on : .off, tint: Screen.analyze.tint, disabled: !safe) {
                if on { model.bigSelected.remove(f.path) } else { model.bigSelected.insert(f.path) }
            }
            Image(nsImage: NSWorkspace.shared.icon(forFile: f.path)).resizable().frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(f.name).font(.system(size: 13.5, weight: .medium)).lineLimit(1)
                Text(Fmt.shortPath((f.path as NSString).deletingLastPathComponent) + (f.ageDays.map { " · не открывался \($0) дн." } ?? ""))
                    .font(.caption).foregroundStyle(.white.opacity(0.5)).lineLimit(1).truncationMode(.middle)
            }
            Spacer()
            Text(Fmt.bytes(f.size)).font(.system(size: 13, weight: .semibold)).monospacedDigit()
            Button { revealInFinder(f.path) } label: { Image(systemName: "magnifyingglass") }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.5))
        }
        .padding(.horizontal, 14).padding(.vertical, 7)
    }
}

struct DuplicatesTab: View {
    @EnvironmentObject var model: AnalyzeModel

    var body: some View {
        Card(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Одинаковые файлы").font(.headline)
                        Text("«Загрузки», «Документы», «Рабочий стол», «Изображения», «Фильмы», «Музыка»; файлы от 1 МБ, сравнение по содержимому (SHA-256). Отмечены копии, самая свежая остаётся.")
                            .font(.caption).foregroundStyle(.white.opacity(0.6))
                    }
                    Spacer()
                    Button(model.dupes.isEmpty ? "Найти" : "Найти заново") { model.scanDupes() }
                        .buttonStyle(PillButtonStyle(tint: Screen.analyze.tint, prominent: true)).disabled(model.dupesLoading)
                    Button("В Корзину \(Fmt.bytes(selectedBytes))") { model.pendingTrash = Array(model.dupeSelected) }
                        .buttonStyle(PillButtonStyle(tint: Color(hex: 0xFF6B6B), prominent: true)).disabled(model.dupeSelected.isEmpty)
                }
                .padding(14)
                Divider().overlay(Color.white.opacity(0.1))
                if model.dupesLoading {
                    let p = model.dupesProgress
                    HStack(spacing: 12) {
                        if p.total > 0 {
                            ProgressView(value: Double(p.checked), total: Double(max(p.total, 1)))
                                .frame(width: 160).tint(Screen.analyze.tint)
                            Text("Проверено \(p.checked) из \(p.total)" + (p.fromCache > 0 ? " · из кэша \(p.fromCache)" : "") + (p.name.isEmpty ? "" : " · \(p.name)"))
                                .font(.caption).foregroundStyle(.white.opacity(0.7)).lineLimit(1).truncationMode(.middle)
                        } else {
                            Spinner(label: "Ищу файлы: \(p.listed)")
                        }
                        Spacer()
                        Button("Остановить") { model.stopDupes() }.buttonStyle(PillButtonStyle(tint: .white.opacity(0.6)))
                    }
                    .padding(14)
                }
                if !model.dupesLoading && model.dupes.isEmpty { Text("Дубликатов пока не найдено.").foregroundStyle(.white.opacity(0.6)).padding(14) }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(model.dupes) { g in group(g) }
                    }
                    .padding(14)
                }
            }
        }
    }

    var selectedBytes: Int64 {
        model.dupes.flatMap(\.files).filter { model.dupeSelected.contains($0.path) }.reduce(0) { $0 + $1.size }
    }

    func group(_ g: DuplicateGroup) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("\(g.files.first?.name ?? "") — \(Fmt.plural(g.files.count, "копия", "копии", "копий"))").font(.system(size: 13.5, weight: .semibold))
                Spacer()
                Text("лишнее \(Fmt.bytes(g.wasted))").font(.caption).foregroundStyle(.white.opacity(0.6))
            }
            ForEach(g.files) { f in
                let on = model.dupeSelected.contains(f.path)
                HStack(spacing: 8) {
                    CheckBox(state: on ? .on : .off, tint: Screen.analyze.tint, disabled: !FileTools.isSafeToTrash(f.path)) {
                        if on { model.dupeSelected.remove(f.path) } else { model.dupeSelected.insert(f.path) }
                    }
                    Text(Fmt.shortPath(f.path)).font(.system(size: 12)).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(Fmt.bytes(f.size)).font(.caption.monospacedDigit())
                    Button { revealInFinder(f.path) } label: { Image(systemName: "magnifyingglass").font(.caption) }.buttonStyle(.plain)
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.05)))
    }
}

/// Disk map: every folder as a rectangle proportional to its size (like GrandPerspective, one level).
struct DiskMap: View {
    let entries: [AnalyzeEntry]
    let open: (AnalyzeEntry) -> Void
    @UIState private var hovered: String?

    static let palette: [Color] = [Color(hex: 0xFF9F45), Color(hex: 0x5AA8FF), Color(hex: 0x7CE38B), Color(hex: 0xB49BFF),
                                   Color(hex: 0xFF6B8B), Color(hex: 0x52E0D3), Color(hex: 0xFFD166), Color(hex: 0x9AD1FF)]

    var body: some View {
        GeometryReader { geo in
            let list = entries.filter { $0.size > 0 }.sorted { $0.size > $1.size }
            let tiles = Treemap.layout(list.map { Double($0.size) }, in: CGRect(origin: .zero, size: geo.size))
            ZStack(alignment: .topLeading) {
                ForEach(tiles) { t in
                    let e = list[t.id]
                    let c = Self.palette[t.id % Self.palette.count]
                    RoundedRectangle(cornerRadius: 6)
                        .fill(LinearGradient(colors: [c.opacity(hovered == e.id ? 0.95 : 0.75), c.opacity(0.45)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .overlay(alignment: .topLeading) {
                            if t.rect.width > 70 && t.rect.height > 34 {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(RU.analyzeName(e.name)).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                                    Text(Fmt.bytes(e.size)).font(.system(size: 11)).opacity(0.85)
                                }
                                .foregroundStyle(.black.opacity(0.8)).padding(6)
                            }
                        }
                        .frame(width: max(t.rect.width - 2, 1), height: max(t.rect.height - 2, 1))
                        .offset(x: t.rect.minX + 1, y: t.rect.minY + 1)
                        .onHover { hovered = $0 ? e.id : nil }
                        .onTapGesture { open(e) }
                        .help("\(RU.analyzeName(e.name)) — \(Fmt.bytes(e.size))\n\(Fmt.shortPath(e.path))")
                }
            }
        }
        .frame(minHeight: 420)
    }
}

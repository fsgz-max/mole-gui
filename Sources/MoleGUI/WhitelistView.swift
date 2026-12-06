import SwiftUI

/// Editor for what is never cleaned: the app's protected folders and Mole's whitelist file.
@MainActor
final class WhitelistModel: ObservableObject {
    struct Entry: Identifiable, Hashable {
        enum Kind { case builtIn, custom, moleDefault, user }
        let pattern: String
        let kind: Kind
        var id: String { pattern }
        var exists: Bool {
            let p = pattern.hasPrefix("~") ? NSHomeDirectory() + pattern.dropFirst() : pattern
            return p.contains("*") || FileManager.default.fileExists(atPath: p)
        }
    }

    @Published var protected: [Entry] = []
    @Published var mole: [Entry] = []
    @Published var keepDSStore = true
    @Published var keepFinderMeta = true
    @Published var newPattern = ""
    @Published var message: String?

    func load() {
        try? Whitelist.ensureProtected()
        protected = Protection.builtIn.map { Entry(pattern: $0.path, kind: .builtIn) }
            + Protection.custom.map { Entry(pattern: $0, kind: .custom) }
        let lines = Whitelist.entries(of: Whitelist.read() ?? "")
        keepDSStore = lines.contains("DS_STORE")
        keepFinderMeta = lines.contains("FINDER_METADATA")
        let defaults = Set(Whitelist.moleDefaults)
        let mine = Set(Protection.protectedPaths)
        mole = lines.filter { !mine.contains($0) && $0 != "DS_STORE" && $0 != "FINDER_METADATA" }
            .map { Entry(pattern: $0, kind: defaults.contains($0) ? .moleDefault : .user) }
    }

    var editable: Bool { !Whitelist.busy }

    func addProtected(_ paths: [String]) {
        guard editable else { message = "Идёт очистка: белый список можно менять после неё."; return }
        Protection.protect(paths)
        message = "Добавлено в защиту: \(paths.map { Fmt.shortPath($0) }.joined(separator: ", "))"
        load()
    }

    func addPattern() {
        let p = newPattern.trimmingCharacters(in: .whitespaces)
        guard !p.isEmpty else { return }
        guard p.hasPrefix("/") || p.hasPrefix("~") else { message = "Нужен полный путь: начинается с / или ~"; return }
        addProtected([p])
        newPattern = ""
    }

    func remove(_ e: Entry) {
        guard editable, e.kind != .builtIn else { return }
        if e.kind == .custom { Protection.unprotect(e.pattern) } else { Whitelist.removeLines([e.pattern]) }
        message = "Убрано из белого списка: \(Fmt.shortPath(e.pattern))"
        load()
    }

    func setSentinel(_ name: String, _ on: Bool) {
        guard editable else { return }
        if on { Whitelist.addLines([name]) } else { Whitelist.removeLines([name]) }
        load()
    }

    func restoreMoleDefaults() {
        guard editable else { return }
        Whitelist.addLines(Whitelist.moleDefaults)
        message = "Умолчания Mole возвращены."
        load()
    }
}

struct WhitelistView: View {
    @EnvironmentObject var model: WhitelistModel
    @UIState private var removeTarget: WhitelistModel.Entry?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ScreenHeader(screen: .whitelist, subtitle: "Что очистка и удаление программ не трогают никогда. Хранится в белом списке Mole, поэтому действует и для mo в Терминале.")
                if let m = model.message {
                    Label(m, systemImage: "info.circle.fill").padding(10).frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.1)))
                }
                if !model.editable {
                    Label("Сейчас идёт очистка: изменения будут доступны после неё.", systemImage: "hourglass").foregroundStyle(.yellow)
                }
                protectedCard
                moleCard
            }
            .padding(24)
        }
        .onAppear { model.load() }
        .alert("Убрать из белого списка?", isPresented: Binding(get: { removeTarget != nil }, set: { if !$0 { removeTarget = nil } })) {
            Button("Убрать", role: .destructive) { if let e = removeTarget { model.remove(e) }; removeTarget = nil }
            Button("Отмена", role: .cancel) { removeTarget = nil }
        } message: { Text("«\(removeTarget.map { Fmt.shortPath($0.pattern) } ?? "")» снова сможет попасть в очистку.") }
    }

    var protectedCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Всегда защищено", systemImage: "lock.shield.fill").font(.headline).foregroundStyle(Screen.whitelist.tint)
                    Spacer()
                    Button("Добавить папку или файл…") { choose() }.buttonStyle(PillButtonStyle(tint: Screen.whitelist.tint, prominent: true))
                }
                HStack {
                    TextField("Путь или шаблон, например ~/Library/Caches/MyApp*", text: $model.newPattern)
                        .textFieldStyle(.plain).padding(8)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.08)))
                        .onSubmit { model.addPattern() }
                    Button("Добавить") { model.addPattern() }.buttonStyle(PillButtonStyle())
                }
                ForEach(model.protected) { e in row(e) }
                Text("Защищено и само содержимое папки, и папки, в которых она лежит: Mole не удалит их целиком.")
                    .font(.caption).foregroundStyle(.white.opacity(0.55))
            }
        }
    }

    var moleCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Белый список Mole", systemImage: "list.bullet.rectangle").font(.headline).foregroundStyle(Screen.whitelist.tint)
                    Spacer()
                    Button("Вернуть умолчания Mole") { model.restoreMoleDefaults() }.buttonStyle(PillButtonStyle())
                    Button("Открыть файл") { revealInFinder(Whitelist.file.path) }.buttonStyle(PillButtonStyle())
                }
                Toggle("Не удалять файлы .DS_Store", isOn: Binding(get: { model.keepDSStore }, set: { model.setSentinel("DS_STORE", $0) }))
                Toggle("Не удалять служебные файлы Finder (._*)", isOn: Binding(get: { model.keepFinderMeta }, set: { model.setSentinel("FINDER_METADATA", $0) }))
                ForEach(model.mole) { e in row(e) }
                Text("Встроенную защиту Mole (кэши Spotlight, шрифтов, iCloud, Poetry и т. п.) убрать нельзя, она действует всегда.")
                    .font(.caption).foregroundStyle(.white.opacity(0.55))
            }
            .toggleStyle(.switch)
        }
    }

    func row(_ e: WhitelistModel.Entry) -> some View {
        HStack(spacing: 10) {
            Image(systemName: e.kind == .builtIn ? "lock.fill" : (e.pattern.contains("*") ? "asterisk" : "folder"))
                .foregroundStyle(e.kind == .builtIn ? .yellow : .white.opacity(0.7)).frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(Fmt.shortPath(e.pattern)).font(.system(size: 13, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                Text(badge(e) + (e.exists ? "" : " · сейчас не существует")).font(.caption2).foregroundStyle(.white.opacity(0.5))
            }
            Spacer()
            if !e.pattern.contains("*") {
                Button { revealInFinder(e.pattern) } label: { Image(systemName: "magnifyingglass") }.buttonStyle(.plain).help("Показать в Finder")
            }
            if e.kind != .builtIn {
                Button { removeTarget = e } label: { Image(systemName: "minus.circle.fill") }.buttonStyle(.plain)
                    .foregroundStyle(Color(hex: 0xFF6B6B)).help("Убрать из белого списка")
            }
        }
        .padding(.vertical, 3)
    }

    func badge(_ e: WhitelistModel.Entry) -> String {
        switch e.kind {
        case .builtIn: return "защита приложения: \(Protection.title(for: e.pattern) ?? "")"
        case .custom: return "добавлено вами"
        case .moleDefault: return "Mole по умолчанию"
        case .user: return "строка белого списка"
        }
    }

    func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.showsHiddenFiles = true
        panel.directoryURL = URL(fileURLWithPath: NSHomeDirectory() + "/Library")
        panel.prompt = "Защитить"
        if panel.runModal() == .OK { model.addProtected(panel.urls.map(\.path)) }
    }
}

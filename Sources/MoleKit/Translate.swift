import AppKit

/// Russian names for Mole's English labels. Unknown labels stay as Mole prints them.
enum RU {
    struct SectionInfo { let title: String; let symbol: String; let note: String }

    static func section(_ name: String) -> SectionInfo {
        switch name {
        case "User essentials":
            return .init(title: "Кэши, журналы и Корзина", symbol: "person.crop.circle",
                         note: "Кэши и журналы программ в вашей папке, а также Корзина.")
        case "App caches":
            return .init(title: "Кэши macOS и приложений", symbol: "app.badge",
                         note: "Временные данные служб macOS и приложений из App Store.")
        case "Browsers":
            return .init(title: "Браузеры", symbol: "globe",
                         note: "Кэш страниц, шейдеров и обновлений браузеров. Закладки, пароли и история не затрагиваются.")
        case "Cloud & Office":
            return .init(title: "Облако и офис", symbol: "icloud",
                         note: "Временные файлы офисных и облачных программ.")
        case "Developer tools":
            return .init(title: "Инструменты разработчика", symbol: "hammer",
                         note: "Кэши npm, pip, uv, Homebrew, сборщиков и редакторов. Всё скачается заново при необходимости.")
        case "Apps & utilities":
            return .init(title: "Программы и утилиты", symbol: "square.grid.2x2",
                         note: "Журналы и кэши отдельных программ.")
        case "Virtualization":
            return .init(title: "Виртуализация", symbol: "cpu", note: "Кэши виртуальных машин.")
        case "Application Support":
            return .init(title: "Данные программ: журналы и кэши", symbol: "folder",
                         note: "Только журналы и кэши внутри Application Support. Документы и настройки не трогаются.")
        case "App leftovers":
            return .init(title: "Остатки удалённых программ", symbol: "shippingbox",
                         note: "Файлы программ, которых уже нет на Mac.")
        case "Apple Silicon updates":
            return .init(title: "Обновления Apple Silicon", symbol: "arrow.down.circle", note: "")
        case "Device backups & firmware":
            return .init(title: "Резервные копии устройств и прошивки", symbol: "iphone", note: "")
        case "Time Machine":
            return .init(title: "Time Machine", symbol: "clock.arrow.circlepath", note: "")
        case "Large files":
            return .init(title: "Крупные файлы", symbol: "doc.badge.ellipsis", note: "")
        case "Project artifacts":
            return .init(title: "Артефакты проектов", symbol: "folder.badge.gearshape", note: "")
        default:
            if name.lowercased().contains("system") {
                return .init(title: "Системные кэши", symbol: "gearshape.2", note: "")
            }
            return .init(title: name, symbol: "tray.full", note: "")
        }
    }

    static let exactLabels: [String: String] = [
        "User app cache": "Кэш программ",
        "User app logs": "Журналы программ",
        "Trash": "Корзина",
        "Siri suggestions cache": "Кэш подсказок Siri",
        "Crash reporter data": "Данные отчётов о сбоях",
        "Media analysis temp files": "Временные файлы анализа фото и видео",
        "Geod temp files": "Временные файлы геослужбы",
        "macOS Help system cache": "Кэш справки macOS",
        "Maps geo tile cache": "Кэш плиток Карт",
        "Apple Media Services cache": "Кэш Apple Media Services",
        "Parsecd cache": "Кэш поиска Spotlight (parsecd)",
        "Apple Python cache": "Кэш Python от Apple",
        "Group Containers logs/caches": "Журналы и кэши Group Containers",
        "Handoff clipboard cache": "Кэш буфера обмена Handoff",
        "Application Support logs/caches": "Журналы и кэши в Application Support",
        "Python bytecode cache": "Байт-код Python (__pycache__)",
        "Android emulators": "Эмуляторы Android",
        "Gradle caches": "Кэши Gradle",
        "Nothing to clean": "Нечего чистить",
    ]

    /// "Brave GPU cache" → "Кэш Brave GPU", "Claude logs" → "Журналы Claude".
    static func label(_ s: String) -> String {
        if let exact = exactLabels[s] { return exact }
        let suffixes: [(String, String)] = [
            (" cache directory", "Папка кэша"), (" logs/caches", "Журналы и кэши"),
            (" crash reports", "Отчёты о сбоях"), (" temp files", "Временные файлы"),
            (" old files", "Старые файлы"), (" prebuilds", "Готовые сборки"),
            (" cleanup", "Очистка"), (" cache", "Кэш"), (" caches", "Кэши"), (" logs", "Журналы"),
        ]
        for (suffix, ru) in suffixes where s.hasSuffix(suffix) {
            return ru + " " + s.dropLast(suffix.count)
        }
        return s
    }

    /// "19 items, 2.14GB dry" → "19 объектов, 2,14 ГБ"; "would clean" → "будет очищено".
    static func detail(_ s: String) -> String {
        var out = s.replacingOccurrences(of: " dry", with: "")
        out = replace(out, #"(\d+) items?"#) { Fmt.items(Int($0[1]) ?? 0) }
        out = replace(out, #"(\d+) dirs?"#) { Fmt.plural(Int($0[1]) ?? 0, "папка", "папки", "папок") }
        out = replace(out, #"(\d+(?:\.\d+)?(?:TB|GB|MB|KB|B))\+?"#) { m in
            Fmt.parseMoleSize(m[1]).map { Fmt.bytes($0) } ?? m[0]
        }
        out = replace(out, #"would skip \((\S+) busy\)"#) { "пропуск: \($0[1]) сейчас работает" }
        let words: [(String, String)] = [
            ("would clean", "будет очищено"), ("would empty", "будет очищена"),
            ("would free", "освободит"), ("would skip (whitelist)", "пропуск: в белом списке"),
            ("would skip", "пропуск"), ("protected", "защищено"), ("Skipped", "Пропущено"),
            ("Unable to scan installed applications", "не удалось просканировать программу"),
        ]
        for (en, ru) in words { out = out.replacingOccurrences(of: en, with: ru) }
        return out
    }

    /// Mole now says e.g. "Excellent: Memory Pressure": the verdict, then what lowers the score.
    static func healthNote(_ s: String) -> String? {
        guard let r = s.range(of: ":") else { return nil }
        let rest = s[r.upperBound...].trimmingCharacters(in: .whitespaces)
        let map = ["memory pressure": "давление памяти", "high cpu": "высокая нагрузка ЦП", "disk space": "мало места на диске",
                   "thermal": "нагрев", "swap": "активный своп", "battery": "батарея", "uptime": "давно без перезагрузки"]
        return rest.split(separator: ",").map { part in
            let p = part.trimmingCharacters(in: .whitespaces)
            return map[p.lowercased()] ?? p
        }.joined(separator: ", ")
    }

    static func health(_ full: String) -> String {
        let s = full.components(separatedBy: ":").first?.trimmingCharacters(in: .whitespaces) ?? full
        switch s.lowercased() {
        case "excellent": return "Отлично"
        case "good": return "Хорошо"
        case "fair": return "Нормально"
        case "poor": return "Плохо"
        case "critical": return "Критично"
        default: return s
        }
    }

    static func analyzeName(_ s: String) -> String {
        let map = [
            "Applications": "Программы", "Home": "Домашняя папка", "User Library": "Библиотека пользователя",
            "System Library": "Системная библиотека", "Gradle Cache": "Кэш Gradle",
            "Old Downloads (90d+)": "Старые загрузки (90+ дней)", "Homebrew Cache": "Кэш Homebrew",
            "uv Cache": "Кэш uv", "System Logs": "Журналы", "pip Cache": "Кэш pip", "npm Cache": "Кэш npm",
        ]
        return map[s] ?? s
    }

    private static func replace(_ s: String, _ pattern: String, _ f: ([String]) -> String) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return s }
        var out = s
        for m in re.matches(in: s, range: NSRange(s.startIndex..., in: s)).reversed() {
            var groups: [String] = []
            for i in 0..<m.numberOfRanges {
                if let r = Range(m.range(at: i), in: s) { groups.append(String(s[r])) } else { groups.append("") }
            }
            if let r = Range(m.range, in: out) { out.replaceSubrange(r, with: f(groups)) }
        }
        return out
    }
}

/// Turns a path from Mole's list into the program it belongs to.
enum Owner {
    private static let lock = NSLock()
    /// Guarded by lock: the preview is parsed off the main thread.
    nonisolated(unsafe) private static var cache: [String: String] = [:]

    static func appName(bundleID raw: String) -> String? {
        var id = raw
        if id.hasPrefix("group.") { id.removeFirst(6) }
        for suffix in [".shared", ".ShipIt", ".helper"] where id.hasSuffix(suffix) { id.removeLast(suffix.count) }
        lock.lock(); let cached = cache[id]; lock.unlock()
        if let hit = cached { return hit.isEmpty ? nil : hit }
        var name = ""
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
            name = FileManager.default.displayName(atPath: url.path)
            if name.hasSuffix(".app") { name.removeLast(4) }
        }
        lock.lock(); cache[id] = name; lock.unlock()
        return name.isEmpty ? nil : name
    }

    static func pretty(_ component: String) -> String {
        let known: [String: String] = [
            "BraveSoftware": "Brave", "Code": "VS Code", "GeoServices": "Карты (GeoServices)",
            "UBF8T346G9.Office": "Microsoft Office", "minecraft": "Minecraft",
            "kimi-desktop": "Kimi", "legacylauncher": "Legacy Launcher", "CrashReporter": "Отчёты о сбоях",
            "DiagnosticReports": "Отчёты о сбоях", "Suggestions": "Подсказки Siri",
            "pip": "pip", "Homebrew": "Homebrew", "claude-cli-nodejs": "Claude Code",
        ]
        if let k = known[component] { return k }
        let looksLikeID = component.split(separator: ".").count >= 3
            || component.hasPrefix("com.") || component.hasPrefix("group.")
        if looksLikeID {
            if let app = appName(bundleID: component) { return app }
            if component.hasPrefix("com.apple.") || component.hasPrefix("group.com.apple.") {
                return String(component.split(separator: ".").last ?? "") + " (macOS)"
            }
        }
        return component
    }
}

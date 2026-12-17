import AppKit
import Darwin

/// One line of «Кто занимает память»: an app with all its helper processes, or a single background process.
struct MemoryConsumer: Identifiable, Hashable {
    let id: String              // outermost .app path, or "proc:<name>"
    let name: String
    let bundlePath: String?
    var bytes: UInt64
    var pids: [pid_t]
    let system: Bool            // part of macOS or another user's process: not closed from here
    var apple = false           // runs from /System, /usr: shown as «macOS», else as «служба»
    var note: String?
    var protectedReason: String?
    /// A regular app (quit like ⌘Q) or a background process known to be safe to end.
    var closable: Bool
}

struct MemoryAdvice: Identifiable, Hashable {
    enum Kind { case warn, tip, info }
    let id: String
    let kind: Kind
    let text: String
}

/// Explains where the memory goes and what actually frees it.
enum MemoryDoctor {
    // MARK: Who uses memory

    /// "/Applications/Brave Browser.app/Contents/Frameworks/…/Helper (Renderer).app/…" → "/Applications/Brave Browser.app".
    static func bundleRoot(_ path: String) -> String? {
        guard let r = path.range(of: ".app/") else { return path.hasSuffix(".app") ? path : nil }
        return String(path[..<r.lowerBound]) + ".app"
    }

    /// "608M" → 608 MB, "3520K", "1.2G", "512B".
    static func parseTopSize(_ s: String) -> UInt64? {
        let t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "+", with: "").replacingOccurrences(of: "-", with: "")
        guard let unit = t.last, let v = Double(t.dropLast()) else { return UInt64(t) }
        switch unit {
        case "K": return UInt64(v * 1024)
        case "M": return UInt64(v * 1024 * 1024)
        case "G": return UInt64(v * 1024 * 1024 * 1024)
        case "B": return UInt64(v)
        default: return UInt64(t)
        }
    }

    /// Processes of other users (root, WindowServer…) cannot be read directly; `top` can.
    static func topFootprints(limit: Int = 40) -> [pid_t: (name: String, bytes: UInt64)] {
        let out = Shell.run("/usr/bin/top", ["-l", "1", "-o", "mem", "-n", "\(limit)", "-stats", "pid,mem,command"])
        var res: [pid_t: (String, UInt64)] = [:]
        var started = false
        for line in out.components(separatedBy: "\n") {
            if line.hasPrefix("PID") { started = true; continue }
            guard started else { continue }
            let f = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard f.count == 3, let pid = pid_t(f[0]), let bytes = parseTopSize(String(f[1])) else { continue }
            res[pid] = (String(f[2]).trimmingCharacters(in: .whitespaces), bytes)
        }
        return res
    }

    static let protectedApps: [String: String] = [
        "Claude": "в нём работает Claude Code", "claude": "это Claude Code", "Finder": "нужен системе", "Mole GUI": "это само приложение",
    ]
    /// Background processes that are safe to end: macOS starts them again when they are needed.
    static let safeToEnd: Set<String> = ["GameOverlayUI"]

    static func consumers() -> [MemoryConsumer] {
        let me = getuid()
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [Int32](repeating: 0, count: Int(count) + 32)
        let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
        let top = topFootprints()
        var groups: [String: MemoryConsumer] = [:]
        var pathBuf = [CChar](repeating: 0, count: 4096)
        for pid in pids.prefix(Int(max(n, 0))) where pid > 0 {
            var info = rusage_info_v2()
            let ok = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V2, $0) }
            }
            let bytes: UInt64 = ok == 0 ? info.ri_phys_footprint : (top[pid]?.bytes ?? 0)
            guard bytes > 0 else { continue }
            pathBuf[0] = 0
            let path = proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count)) > 0 ? String(cBuffer: pathBuf) : ""
            var bsd = proc_bsdinfo()
            let hasBSD = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, Int32(MemoryLayout<proc_bsdinfo>.size)) > 0
            let uid = hasBSD ? bsd.pbi_uid : 0
            let procName = top[pid]?.name ?? (path.isEmpty ? "pid \(pid)" : (path as NSString).lastPathComponent)
            let root = bundleRoot(path)
            let key = root ?? "proc:" + procName
            let apple = path.hasPrefix("/System/") || path.hasPrefix("/usr/") || path.hasPrefix("/Library/Apple/") || path.hasPrefix("/sbin/") || path.isEmpty
            let system = uid != me || apple
            if groups[key] == nil {
                var name = procName
                if let root { name = FileManager.default.displayName(atPath: root); if name.hasSuffix(".app") { name.removeLast(4) } }
                groups[key] = MemoryConsumer(id: key, name: name, bundlePath: root, bytes: 0, pids: [], system: system, apple: apple,
                                             note: nil, protectedReason: nil, closable: false)
            }
            groups[key]?.bytes += bytes
            groups[key]?.pids.append(pid)
        }
        let regular = Dictionary(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
            .compactMap { a in a.bundleURL.map { ($0.path, a) } }, uniquingKeysWith: { a, _ in a })
        let selfPath = Bundle.main.bundleURL.path
        return groups.values.map { g in
            var g = g
            g.note = note(g)
            if g.bundlePath == selfPath { g.protectedReason = "это само приложение" }
            else if let r = protectedApps[g.name] { g.protectedReason = r }
            else if g.bundlePath?.contains("/Application Support/Claude/") == true { g.protectedReason = "это Claude Code" }
            g.closable = g.protectedReason == nil && ((g.bundlePath.flatMap { regular[$0] } != nil) || safeToEnd.contains(g.name))
            return g
        }
        .filter { $0.bytes >= 20_000_000 }
        .sorted { $0.bytes > $1.bytes }
    }

    static let browsers: [String: String] = [
        "Brave Browser": "brave://settings/performance", "Google Chrome": "chrome://settings/performance",
        "Microsoft Edge": "edge://settings/system", "Opera": "opera://settings", "Arc": "", "Vivaldi": "", "Yandex": "",
        "Firefox": "about:preferences", "Safari": "",
    ]

    static func note(_ g: MemoryConsumer) -> String? {
        let n = g.name
        if browsers[n] != nil {
            return "Браузер: каждая вкладка и расширение — отдельный процесс (здесь \(g.pids.count))."
        }
        let known: [(String, String)] = [
            ("WindowServer", "Рисует окна и экран. Растёт с числом окон и мониторов; закрыть нельзя."),
            ("RTProtectionDaemon", "Защита Malwarebytes в реальном времени."), ("com.malwarebytes", "Служба Malwarebytes."),
            ("Malwarebytes", "Антивирус. macOS и так защищает себя (XProtect)."),
            ("GameOverlayUI", "Оверлей игр macOS. Остаётся в памяти после игры; завершить безопасно."),
            ("Siri", "Siri и Apple Intelligence."), ("mediaanalysisd", "Анализ фото и видео для поиска; временно."),
            ("photoanalysisd", "Анализ фотографий; временно."), ("mds_stores", "Индексация Spotlight."), ("mds", "Spotlight."),
            ("corespotlightd", "Spotlight."), ("softwareupdated", "Обновление macOS."), ("VTDecoderXPCService", "Декодирование видео."),
            ("com.apple.WebKit", "Страницы Safari или виджетов."), ("qemu-system", "Эмулятор Android: держит память, пока запущен."),
            ("Docker", "Docker: виртуальная машина держит память, пока запущена."), ("Claude", "Окна чатов Claude и Claude Code."),
            ("claude", "Claude Code."), ("loginwindow", "Вход в систему; закрыть нельзя."), ("Finder", "Finder."),
            ("Dock", "Dock."), ("Widget", "Виджет рабочего стола."),
        ]
        return known.first { n.hasPrefix($0.0) || n.contains($0.0) }?.1
    }

    // MARK: Verdict and advice

    static func pressureName(_ p: Int) -> String { p >= 4 ? "критическое" : (p >= 2 ? "повышенное" : "нормальное") }

    /// Headline and explanation for the numbers right now.
    static func verdict(_ m: MemorySample) -> (title: String, text: String, level: Int) {
        let used = "Занято \(Int(m.usedPercent.rounded())) % — \(Fmt.bytes(Int64(m.used))) из \(Fmt.bytes(Int64(m.total)))."
        if m.pressure >= 4 {
            return ("Памяти не хватает", used + " Давление памяти критическое: macOS выгружает данные на диск, всё тормозит. Закройте самые тяжёлые программы из списка ниже.", 2)
        }
        if m.pressure >= 2 {
            return ("Памяти впритык", used + " Давление повышенное: macOS уже начинает выгружать данные на диск. Закройте одну-две тяжёлые программы.", 1)
        }
        var text = used + " Давление памяти нормальное — памяти хватает, тормозить из-за неё ничего не будет."
        text += " Так и задумано: macOS не держит память пустой. Данные фоновых программ она сжимает, а не выгружает на диск"
        if m.compressedOriginal > 0 {
            text += " (сейчас \(Fmt.bytes(Int64(m.compressedOriginal))) данных ужато в \(Fmt.bytes(Int64(m.compressed))))"
        }
        text += ", поэтому «занято» почти всегда 50–75 %. Волноваться стоит, когда давление станет жёлтым или красным."
        return ("Всё в порядке", text, 0)
    }

    static func advice(_ m: MemorySample, consumers: [MemoryConsumer], uptime: TimeInterval) -> [MemoryAdvice] {
        var out: [MemoryAdvice] = []
        let total = Double(max(m.total, 1))
        if m.pressure >= 2 {
            out.append(.init(id: "pressure", kind: .warn, text: "Давление памяти \(pressureName(m.pressure)). Быстрее всего поможет закрыть самые тяжёлые программы в списке слева."))
        }
        for c in consumers where browsers[c.name] != nil && (c.bytes > 700_000_000 || c.pids.count > 8) {
            let url = browsers[c.name] ?? ""
            out.append(.init(id: "browser.\(c.name)", kind: .tip,
                             text: "\(c.name): \(Fmt.bytes(Int64(c.bytes))) в \(c.pids.count) процессах. Закройте лишние вкладки" + (url.isEmpty ? "." : " или включите экономию памяти: \(url)")))
        }
        if Double(m.compressed) / total > 0.2 {
            out.append(.init(id: "compressed", kind: .info,
                             text: "Сжатая память — \(Fmt.bytes(Int64(m.compressed))): данные фоновых программ" + (m.compressedOriginal > 0 ? " (\(Fmt.bytes(Int64(m.compressedOriginal))) до сжатия)" : "") + ". Освободится, только когда эти программы закроют; «Сбросить кэш файлов» её не трогает."))
        }
        if m.swapUsed > 1_000_000_000 {
            out.append(.init(id: "swap", kind: .tip, text: "На диске \(Fmt.bytes(Int64(m.swapUsed))) свопа: памяти когда-то не хватило. Перезагрузка его очистит."))
        }
        let days = Int(uptime / 86400)
        if days >= 3 {
            out.append(.init(id: "uptime", kind: .tip, text: "Mac работает без перезагрузки \(Fmt.plural(days, "день", "дня", "дней")). Перезагрузка сбрасывает накопившиеся сжатую память и своп."))
        }
        for c in consumers where c.closable && safeToEnd.contains(c.name) {
            out.append(.init(id: "leftover.\(c.name)", kind: .tip, text: "\(c.name) держит \(Fmt.bytes(Int64(c.bytes))) — его можно завершить кнопкой в списке, macOS запустит его снова, когда понадобится."))
        }
        if let mb = consumers.first(where: { $0.name.hasPrefix("RTProtectionDaemon") || $0.name.contains("Malwarebytes") }) {
            let all = consumers.filter { $0.name.hasPrefix("RTProtectionDaemon") || $0.name.contains("malwarebytes") || $0.name.contains("Malwarebytes") }
                .reduce(0) { $0 + $1.bytes }
            out.append(.init(id: "malwarebytes", kind: .info, text: "Malwarebytes держит около \(Fmt.bytes(Int64(max(all, mb.bytes)))) на защиту в реальном времени. Если она не нужна, её можно выключить в Malwarebytes или удалить программу."))
        }
        if out.isEmpty || (m.pressure < 2 && out.allSatisfy { $0.kind == .info }) {
            out.insert(.init(id: "ok", kind: .info, text: "Делать ничего не нужно: памяти хватает. Закрывать программы стоит, только если Mac начал тормозить."), at: 0)
        }
        return out
    }
}

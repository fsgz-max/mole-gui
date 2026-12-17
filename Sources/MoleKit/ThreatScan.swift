import Foundation

/// «Подозрительные места»: what stealers and adware leave behind on a Mac. Reads only; removal is up to the user.
struct ThreatFinding: Identifiable, Hashable {
    enum Level: Int { case danger = 0, warn = 1, info = 2 }
    let id: String
    let level: Level
    let title: String
    let location: String
    let excerpt: String
    let why: String
    let fix: String
    var reveal: String?
}

enum ThreatScan {
    static let home = NSHomeDirectory()

    static func run() -> [ThreatFinding] {
        var out: [ThreatFinding] = []
        out += shellProfiles()
        out += cron()
        out += loginHooks()
        out += autostart()
        out += hiddenPrograms()
        out += tempPrograms()
        out += processes()
        out += profiles()
        out += hosts()
        out += proxyAndDNS()
        out += sshKeys()
        out += BrowserExtensions.scan()
        return out.sorted { ($0.level.rawValue, $0.title) < ($1.level.rawValue, $1.title) }
    }

    // MARK: Shell start-up files

    struct Rule { let pattern: String; let level: ThreatFinding.Level; let title: String; let why: String }

    /// Lines that run code from the internet, hide it in base64 or switch macOS protections off.
    static let lineRules: [Rule] = [
        Rule(pattern: #"(curl|wget)\b[^#\n]*\|\s*(sudo\s+)?(ba|z|da|k)?sh\b"#, level: .danger, title: "Скачивает и сразу выполняет код",
             why: "Каждый запуск Терминала скачивает скрипт из интернета и выполняет его. Так закрепляются стилеры."),
        Rule(pattern: #"base64\s+(-d|-D|--decode)[^#\n]*\|\s*(ba|z)?sh|eval\s+"?\$\((echo|printf)\s+['"]?[A-Za-z0-9+/=]{40,}"#, level: .danger,
             title: "Скрытая команда в base64", why: "Команда зашифрована в base64, чтобы её не было видно глазом. Обычные настройки так не пишут."),
        Rule(pattern: #"DYLD_INSERT_LIBRARIES"#, level: .danger, title: "Подмена библиотек (DYLD_INSERT_LIBRARIES)",
             why: "Подгружает чужую библиотеку в каждую запущенную программу — приём вредоносных программ."),
        Rule(pattern: #"osascript[^#\n]*do shell script"#, level: .warn, title: "AppleScript запускает команды",
             why: "osascript с «do shell script» часто используют, чтобы показать поддельное окно пароля."),
        Rule(pattern: #"xattr\s+(-[a-z]*[dcr][a-z]*\s+)+(com\.apple\.quarantine)?"#, level: .warn, title: "Снимает карантин с файлов",
             why: "Атрибут карантина заставляет Gatekeeper проверить скачанную программу. Снимать его при каждом запуске Терминала незачем."),
        Rule(pattern: #"(^|[\s;&|"'])(/private)?/(tmp|var/tmp)/\S+|/Users/Shared/\S+"#, level: .warn, title: "Запуск из временной папки",
             why: "Программы из /tmp и /Users/Shared — частый след установщиков-однодневок и вирусов."),
        Rule(pattern: #"launchctl\s+(load|bootstrap|submit)"#, level: .warn, title: "Ставит службу автозапуска",
             why: "Файл настроек Терминала не должен регистрировать службы при каждом запуске."),
        Rule(pattern: #"python3?\s+-c\s+[^#\n]*(base64|urllib|exec\()"#, level: .warn, title: "Python выполняет скрытый код",
             why: "Однострочник Python с base64, загрузкой из сети или exec — похоже на загрузчик."),
    ]

    static let profileFiles = [".zshrc", ".zprofile", ".zshenv", ".zlogin", ".zlogout", ".bash_profile", ".bashrc", ".profile",
                               ".config/fish/config.fish"].map { home + "/" + $0 }
        + ["/etc/zshrc", "/etc/zprofile", "/etc/zshenv", "/etc/profile", "/etc/bashrc"]

    static func shellProfiles() -> [ThreatFinding] {
        var out: [ThreatFinding] = []
        for file in profileFiles {
            guard let text = try? String(contentsOfFile: file, encoding: .utf8) else { continue }
            out += scanLines(text, file: file, fix: "Откройте файл в текстовом редакторе и удалите строку, затем перезапустите Терминал. Если не знаете, откуда строка взялась, — смените пароль Mac.")
        }
        return out
    }

    static func scanLines(_ text: String, file: String, fix: String) -> [ThreatFinding] {
        var out: [ThreatFinding] = []
        for (n, raw) in text.components(separatedBy: "\n").enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            for r in lineRules where line.range(of: r.pattern, options: [.regularExpression, .caseInsensitive]) != nil {
                out.append(ThreatFinding(id: "\(file):\(n):\(r.title)", level: r.level, title: r.title,
                                         location: "\(Fmt.shortPath(file)), строка \(n + 1)", excerpt: String(line.prefix(180)),
                                         why: r.why, fix: fix, reveal: file))
                break
            }
        }
        return out
    }

    // MARK: Scheduled jobs and login hooks

    static func cron() -> [ThreatFinding] {
        var out: [ThreatFinding] = []
        let user = Shell.run("/usr/bin/crontab", ["-l"])
        let jobs = user.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") && !$0.contains("no crontab") }
        for (i, job) in jobs.enumerated() {
            let bad = lineRules.contains { $0.level == .danger && job.range(of: $0.pattern, options: [.regularExpression, .caseInsensitive]) != nil }
            out.append(ThreatFinding(id: "cron.\(i)", level: bad ? .danger : .warn, title: "Задание cron",
                                     location: "crontab пользователя", excerpt: String(job.prefix(180)),
                                     why: "cron запускает команду по расписанию. На Mac его почти никто не использует, а вирусы — используют.",
                                     fix: "Если задание не ваше: в Терминале crontab -e и удалите строку (или crontab -r, чтобы убрать все)."))
        }
        if let etc = try? String(contentsOfFile: "/etc/crontab", encoding: .utf8),
           etc.components(separatedBy: "\n").contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !$0.hasPrefix("#") }) {
            out.append(ThreatFinding(id: "cron.etc", level: .warn, title: "Системный crontab", location: "/etc/crontab",
                                     excerpt: "", why: "В чистой macOS этого файла нет.",
                                     fix: "Посмотрите содержимое; если не ваше — удалите файл командой sudo rm /etc/crontab (пароль вводите сами).",
                                     reveal: "/etc/crontab"))
        }
        return out
    }

    static func loginHooks() -> [ThreatFinding] {
        var out: [ThreatFinding] = []
        for (domain, path) in [("com.apple.loginwindow", home + "/Library/Preferences/com.apple.loginwindow.plist"),
                               ("/Library/Preferences/com.apple.loginwindow", "/Library/Preferences/com.apple.loginwindow.plist")] {
            let d = NSDictionary(contentsOfFile: path) as? [String: Any] ?? [:]
            for key in ["LoginHook", "LogoutHook"] {
                guard let v = d[key] as? String, !v.isEmpty else { continue }
                out.append(ThreatFinding(id: "hook.\(path).\(key)", level: .danger, title: key == "LoginHook" ? "Скрипт при входе (LoginHook)" : "Скрипт при выходе (LogoutHook)",
                                         location: Fmt.shortPath(path), excerpt: v,
                                         why: "Устаревший способ запускать скрипт от root при входе в систему. Современные программы его не используют.",
                                         fix: "В Терминале: sudo defaults delete \(domain) \(key) (пароль вводите сами), затем удалите сам скрипт."))
            }
        }
        return out
    }

    // MARK: Autostart that pretends to be Apple or runs hidden programs

    static func autostart() -> [ThreatFinding] {
        var out: [ThreatFinding] = []
        for dir in Watchers.autostartDirs {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where name.hasSuffix(".plist") {
                let path = dir + "/" + name
                let d = NSDictionary(contentsOfFile: path) as? [String: Any] ?? [:]
                let label = d["Label"] as? String ?? name
                let args = (d["ProgramArguments"] as? [String]) ?? []
                let program = (d["Program"] as? String) ?? args.first ?? ""
                let command = ([program] + args.dropFirst()).joined(separator: " ")
                var reasons: [String] = []
                var level = ThreatFinding.Level.warn
                if label.hasPrefix("com.apple.") {
                    reasons.append("называется как служба Apple, но лежит не в системной папке — свои службы Apple хранит в /System/Library")
                    level = .danger
                }
                if isHiddenOrTemp(program) || args.contains(where: isHiddenOrTemp) {
                    reasons.append("запускает программу из скрытой или временной папки")
                    level = .danger
                }
                if ["/bin/bash", "/bin/sh", "/bin/zsh", "/usr/bin/osascript", "/usr/bin/python3"].contains(program),
                   command.range(of: #"curl|base64|while |sleep |http"#, options: .regularExpression) != nil {
                    reasons.append("в автозапуске крутится скрипт оболочки со скачиванием или бесконечным циклом")
                    level = .danger
                }
                guard !reasons.isEmpty else { continue }
                out.append(ThreatFinding(id: "auto.\(path)", level: level, title: "Подозрительный автозапуск: \(label)",
                                         location: Fmt.shortPath(path), excerpt: String(command.prefix(200)),
                                         why: reasons.joined(separator: "; ").capitalizedFirst + ".",
                                         fix: dir.hasPrefix(home)
                                            ? "В Терминале: launchctl bootout gui/$(id -u) \"\(path)\", затем переместите файл и программу, которую он запускает, в Корзину."
                                            : "В Терминале (пароль вводите сами): sudo launchctl bootout system \"\(path)\", затем удалите файл и программу, которую он запускает.",
                                         reveal: path))
            }
        }
        return out
    }

    static func isHiddenOrTemp(_ p: String) -> Bool {
        if p.hasPrefix("/tmp/") || p.hasPrefix("/private/tmp/") || p.hasPrefix("/var/tmp/") || p.hasPrefix("/private/var/tmp/") || p.hasPrefix("/Users/Shared/") { return true }
        guard p.hasPrefix(home + "/") else { return false }
        return p.dropFirst(home.count).split(separator: "/").dropLast().contains { $0.hasPrefix(".") && $0 != ".local" }
    }

    // MARK: Programs hidden in the home folder or temporary folders

    /// Mach-O or an executable script.
    static func isProgram(_ path: String) -> Bool {
        guard let h = FileHandle(forReadingAtPath: path) else { return false }
        defer { try? h.close() }
        let head = [UInt8](h.readData(ofLength: 4))
        guard head.count == 4 else { return false }
        let magic = UInt32(head[0]) << 24 | UInt32(head[1]) << 16 | UInt32(head[2]) << 8 | UInt32(head[3])
        if [0xfeedface, 0xfeedfacf, 0xcefaedfe, 0xcffaedfe, 0xcafebabe, 0xbebafeca].contains(magic) { return true }
        return head[0] == 0x23 && head[1] == 0x21 && FileManager.default.isExecutableFile(atPath: path)
    }

    static func hiddenPrograms() -> [ThreatFinding] {
        var out: [ThreatFinding] = []
        let fm = FileManager.default
        // ~/.helper, ~/.agent: files right in the home folder. ~/Library/Application Support/.com.apple.x/: hidden folders there.
        for name in (try? fm.contentsOfDirectory(atPath: home)) ?? [] where name.hasPrefix(".") {
            let p = home + "/" + name
            var dir: ObjCBool = false
            if fm.fileExists(atPath: p, isDirectory: &dir), !dir.boolValue, isProgram(p) {
                out.append(hidden(p, why: "Программа прямо в домашней папке, скрытая точкой в имени. Так прячутся стилеры (например, ~/.helper)."))
            }
        }
        let support = home + "/Library/Application Support"
        for name in (try? fm.contentsOfDirectory(atPath: support)) ?? [] where name.hasPrefix(".") {
            let dir = support + "/" + name
            for f in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] where isProgram(dir + "/" + f) {
                out.append(hidden(dir + "/" + f, why: "Программа в скрытой папке Application Support\(name.hasPrefix(".com.apple") ? ", замаскированной под Apple" : ""). Обычные программы так не прячутся."))
            }
        }
        return out
    }

    static func hidden(_ p: String, why: String) -> ThreatFinding {
        ThreatFinding(id: "hidden.\(p)", level: .danger, title: "Скрытая программа", location: Fmt.shortPath(p), excerpt: "",
                      why: why, fix: "Сначала проверьте автозапуск и процессы выше: что её запускает. Затем переместите файл в Корзину и смените пароль Mac.",
                      reveal: p)
    }

    static func tempPrograms() -> [ThreatFinding] {
        var out: [ThreatFinding] = []
        let fm = FileManager.default
        let me = getuid()
        for dir in ["/private/tmp", "/private/var/tmp", "/Users/Shared"] {
            for name in (try? fm.contentsOfDirectory(atPath: dir)) ?? [] {
                // Our own build/test folders and Apple's sockets are not programs; skip tools that keep their working dirs here.
                if name.hasPrefix("com.apple") || name.hasPrefix("claude-") || name == "powerlog" { continue }
                let p = dir + "/" + name
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: p, isDirectory: &isDir) else { continue }
                let owner = (try? fm.attributesOfItem(atPath: p))?[.ownerAccountID] as? NSNumber
                let candidates = isDir.boolValue
                    ? ((try? fm.contentsOfDirectory(atPath: p)) ?? []).prefix(200).map { p + "/" + $0 }
                    : [p]
                for c in candidates where isProgram(c) || c.hasSuffix(".app") {
                    let mine = owner?.uint32Value == me
                    out.append(ThreatFinding(id: "tmp.\(c)", level: name.hasPrefix(".") ? .danger : .warn, title: "Программа во временной папке",
                                             location: Fmt.shortPath(c), excerpt: "",
                                             why: "Сюда обычно ничего не устанавливают. Стилеры распаковываются в /tmp под скрытыми именами." + (mine ? "" : " Владелец — другой пользователь или root."),
                                             fix: "Если не знаете, что это, — переместите в Корзину (для файлов root: sudo rm, пароль вводите сами).",
                                             reveal: c))
                    if out.count > 40 { return out }
                }
            }
        }
        return out
    }

    // MARK: Running processes

    static func processes() -> [ThreatFinding] {
        var out: [ThreatFinding] = []
        let ps = Shell.run("/bin/ps", ["-axww", "-o", "pid=,user=,args="])
        for line in ps.components(separatedBy: "\n") {
            let parts = line.trimmingCharacters(in: .whitespaces).split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard parts.count == 3 else { continue }
            let pid = String(parts[0]), user = String(parts[1]), args = String(parts[2])
            let exe = args.components(separatedBy: " -").first?.trimmingCharacters(in: .whitespaces) ?? args
            var why: String?
            if isHiddenOrTemp(exe) && !exe.contains("/claude-") {
                why = "Процесс запущен из скрытой или временной папки."
            } else if args.contains("--remote-debugging-port") && args.contains("--headless") {
                why = "Браузер запущен невидимым и с удалённой отладкой: так воруют cookie и сессии."
            }
            guard let why else { continue }
            out.append(ThreatFinding(id: "ps.\(pid)", level: .danger, title: "Подозрительный процесс (PID \(pid), \(user))",
                                     location: Fmt.shortPath(exe), excerpt: String(args.prefix(200)), why: why,
                                     fix: "Завершите процесс в «Мониторинге системы» или командой kill \(pid), затем найдите, что его запускает (автозапуск выше).",
                                     reveal: FileManager.default.fileExists(atPath: exe) ? exe : nil))
        }
        return out
    }

    // MARK: Profiles, hosts, proxy, DNS, SSH

    static func profiles() -> [ThreatFinding] {
        let text = Shell.run("/usr/bin/profiles", ["list"])
        let ids = text.components(separatedBy: "\n").compactMap { line -> String? in
            guard let r = line.range(of: "profileIdentifier:") else { return nil }
            return line[r.upperBound...].trimmingCharacters(in: .whitespaces)
        }
        var out = ids.map { id -> ThreatFinding in
            let screenTime = id.hasPrefix("com.apple.ManagedSettings")
            return ThreatFinding(id: "profile.\(id)", level: screenTime ? .info : .warn,
                                 title: screenTime ? "Профиль «Экранного времени»" : "Профиль конфигурации",
                                 location: "Системные настройки → Основные → Управление устройством", excerpt: id,
                                 why: screenTime ? "Ставится самой macOS для ограничений «Экранного времени». Это нормально."
                                                 : "Профиль может менять прокси, DNS, сертификаты и настройки браузера. Рекламные вирусы ставят свой профиль.",
                                 fix: screenTime ? "" : "Если профиль не ставили вы или ваша работа: Системные настройки → Основные → Управление устройством → выберите профиль → «−».")
        }
        let enrollment = Shell.run("/usr/bin/profiles", ["status", "-type", "enrollment"])
        if enrollment.contains("MDM enrollment: Yes") {
            out.append(ThreatFinding(id: "mdm", level: .warn, title: "Mac управляется через MDM", location: "profiles status", excerpt: "",
                                     why: "Организация может устанавливать программы и менять настройки.",
                                     fix: "Если это не рабочий Mac — выясните, кто его зарегистрировал."))
        }
        return out
    }

    static func hosts() -> [ThreatFinding] {
        guard let text = try? String(contentsOfFile: "/etc/hosts", encoding: .utf8) else { return [] }
        let defaults: Set<String> = ["127.0.0.1 localhost", "255.255.255.255 broadcasthost", "::1 localhost", "fe80::1%lo0 localhost"]
        var out: [ThreatFinding] = []
        for (n, raw) in text.components(separatedBy: "\n").enumerated() {
            let line = raw.components(separatedBy: "#").first?.trimmingCharacters(in: .whitespaces) ?? ""
            let fields = line.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard fields.count >= 2, !defaults.contains(fields.prefix(2).joined(separator: " ")) else { continue }
            let blocks = fields[0] == "0.0.0.0" || fields[0].hasPrefix("127.") || fields[0] == "::1"
            out.append(ThreatFinding(id: "hosts.\(n)", level: blocks ? .info : .warn,
                                     title: blocks ? "Сайт заблокирован в hosts" : "Сайт перенаправлен в hosts",
                                     location: "/etc/hosts, строка \(n + 1)", excerpt: line,
                                     why: blocks ? "Запросы к этим адресам никуда не уходят. Так блокируют рекламу или проверку лицензии."
                                                 : "Адрес сайта подменён: браузер откроет другой сервер. Так крадут пароли через поддельные сайты.",
                                     fix: "Откройте /etc/hosts (sudo nano /etc/hosts, пароль вводите сами) и удалите строку, если она не ваша.",
                                     reveal: "/etc/hosts"))
            if out.count > 30 { break }
        }
        return out
    }

    static func proxyAndDNS() -> [ThreatFinding] {
        var out: [ThreatFinding] = []
        let proxy = Shell.run("/usr/sbin/scutil", ["--proxy"])
        func value(_ key: String) -> String? {
            guard let r = proxy.range(of: key + " : ") else { return nil }
            return proxy[r.upperBound...].components(separatedBy: "\n").first?.trimmingCharacters(in: .whitespaces)
        }
        for (flag, host, port, name) in [("HTTPEnable", "HTTPProxy", "HTTPPort", "HTTP"), ("HTTPSEnable", "HTTPSProxy", "HTTPSPort", "HTTPS"),
                                         ("SOCKSEnable", "SOCKSProxy", "SOCKSPort", "SOCKS")] where value(flag) == "1" {
            out.append(proxyFinding(name, "\(value(host) ?? "?"):\(value(port) ?? "?")"))
        }
        if value("ProxyAutoConfigEnable") == "1" { out.append(proxyFinding("автонастройка (PAC)", value("ProxyAutoConfigURLString") ?? "?")) }
        let dns = Shell.run("/usr/sbin/scutil", ["--dns"])
        var servers: [String] = []
        for line in dns.components(separatedBy: "\n") where line.contains("nameserver[") {
            if let v = line.components(separatedBy: ": ").last?.trimmingCharacters(in: .whitespaces), !servers.contains(v) { servers.append(v) }
        }
        let unknown = servers.filter { !isKnownDNS($0) }
        if !unknown.isEmpty {
            out.append(ThreatFinding(id: "dns", level: .warn, title: "Незнакомый DNS-сервер", location: "Системные настройки → Сеть → DNS",
                                     excerpt: unknown.joined(separator: ", "),
                                     why: "DNS решает, какой сервер откроется по имени сайта. Чужой DNS может подменять сайты.",
                                     fix: "Если не настраивали сами (VPN, AdGuard и т. п.): Системные настройки → Сеть → ваше подключение → «Подробнее» → DNS → удалите адрес."))
        }
        return out
    }

    static func proxyFinding(_ kind: String, _ target: String) -> ThreatFinding {
        ThreatFinding(id: "proxy.\(kind)", level: .warn, title: "Включён прокси (\(kind))", location: "Системные настройки → Сеть → Прокси",
                      excerpt: target, why: "Весь трафик браузера идёт через этот сервер. Рекламные вирусы включают прокси, чтобы подменять страницы.",
                      fix: "Если прокси не ваш (не VPN и не рабочий): Системные настройки → Сеть → подключение → «Подробнее» → «Прокси» → выключите.")
    }

    /// Router and private addresses, plus well-known public resolvers.
    static func isKnownDNS(_ ip: String) -> Bool {
        let known = ["8.8.8.8", "8.8.4.4", "1.1.1.1", "1.0.0.1", "9.9.9.9", "149.112.112.112", "208.67.222.222", "208.67.220.220",
                     "94.140.14.14", "94.140.15.15", "77.88.8.8", "77.88.8.1", "100.100.100.100", "2001:4860:4860::8888", "2606:4700:4700::1111"]
        if known.contains(ip) { return true }
        if ip.hasPrefix("192.168.") || ip.hasPrefix("10.") || ip.hasPrefix("fe80:") || ip.hasPrefix("fd") || ip.hasPrefix("127.") { return true }
        if ip.hasPrefix("172."), let second = Int(ip.split(separator: ".").dropFirst().first ?? ""), (16...31).contains(second) { return true }
        return ip.hasPrefix("45.90.28.") || ip.hasPrefix("45.90.30.")
    }

    static func sshKeys() -> [ThreatFinding] {
        let path = home + "/.ssh/authorized_keys"
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        let keys = text.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !$0.hasPrefix("#") }
        guard !keys.isEmpty else { return [] }
        return [ThreatFinding(id: "ssh.authorized", level: .warn, title: "Ключи для входа по SSH: \(keys.count)", location: "~/.ssh/authorized_keys",
                              excerpt: keys.map { $0.split(separator: " ").last.map(String.init) ?? "" }.joined(separator: ", "),
                              why: "Владелец такого ключа может войти на Mac без пароля, если включён «Удалённый вход».",
                              fix: "Удалите строки с незнакомыми ключами из файла. Если SSH не нужен — выключите «Удалённый вход» в «Общем доступе».",
                              reveal: path)]
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// Extensions of Chromium browsers that can read every site: a stolen-session risk even when installed on purpose.
enum BrowserExtensions {
    static let roots: [(String, String)] = [
        ("Brave", "BraveSoftware/Brave-Browser"), ("Chrome", "Google/Chrome"), ("Edge", "Microsoft Edge"),
        ("Chromium", "Chromium"), ("Vivaldi", "Vivaldi"), ("Arc", "Arc/User Data"), ("Яндекс Браузер", "Yandex/YandexBrowser"),
    ]
    static let broadHosts: Set<String> = ["<all_urls>", "*://*/*", "http://*/*", "https://*/*", "*://*/", "http://*/", "https://*/"]
    static let strongPermissions: Set<String> = ["debugger", "proxy", "nativeMessaging", "management", "cookies", "webRequest",
                                                 "webRequestBlocking", "history", "clipboardRead", "desktopCapture"]
    /// Parts of Chrome itself that sit among user extensions.
    static let builtIn: Set<String> = ["nmmhkkegccagdldgiimedpiccmgmieda", "ghbmnnjooekpmoecnnnilnnbdlolhkhi", "pkedcjkdefgpdelpbcmbmeomcjbeemfm"]

    static func scan() -> [ThreatFinding] {
        let fm = FileManager.default
        let support = NSHomeDirectory() + "/Library/Application Support/"
        var found: [String: (finding: ThreatFinding, profiles: [String])] = [:]
        for (browser, rel) in roots {
            let base = support + rel
            for profile in (try? fm.contentsOfDirectory(atPath: base)) ?? [] {
                let extDir = base + "/" + profile + "/Extensions"
                for id in (try? fm.contentsOfDirectory(atPath: extDir)) ?? [] where !builtIn.contains(id) && !id.hasPrefix(".") {
                    let versions = ((try? fm.contentsOfDirectory(atPath: extDir + "/" + id)) ?? []).filter { !$0.hasPrefix(".") }.sorted()
                    guard let v = versions.last else { continue }
                    let dir = extDir + "/" + id + "/" + v
                    guard let f = finding(dir: dir, id: id, browser: browser) else { continue }
                    let key = browser + id
                    let where_ = profile == "Default" ? "основной профиль" : profile
                    if found[key] == nil { found[key] = (f, [where_]) } else { found[key]?.profiles.append(where_) }
                }
            }
        }
        return found.values.map { item in
            var f = item.finding
            f = ThreatFinding(id: f.id, level: f.level, title: f.title, location: f.location + " · " + item.profiles.joined(separator: ", "),
                              excerpt: f.excerpt, why: f.why, fix: f.fix, reveal: f.reveal)
            return f
        }
    }

    static func finding(dir: String, id: String, browser: String) -> ThreatFinding? {
        guard let data = FileManager.default.contents(atPath: dir + "/manifest.json"),
              let m = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var perms = Set((m["permissions"] as? [Any] ?? []).compactMap { $0 as? String })
        perms.formUnion((m["host_permissions"] as? [String]) ?? [])
        for cs in (m["content_scripts"] as? [[String: Any]]) ?? [] { perms.formUnion((cs["matches"] as? [String]) ?? []) }
        let broad = !perms.isDisjoint(with: broadHosts)
        guard broad else { return nil }
        let strong = perms.intersection(strongPermissions).sorted()
        let update = m["update_url"] as? String ?? ""
        let fromStore = update.contains("clients2.google.com") || update.contains("edge.microsoft.com") || update.contains("yandex")
        let name = localized(m["name"] as? String ?? id, dir: dir, defaultLocale: m["default_locale"] as? String)
        let level: ThreatFinding.Level = !fromStore ? .warn : (strong.contains(where: { ["debugger", "proxy", "nativeMessaging", "management"].contains($0) }) ? .warn : .info)
        var why = "Видит и может менять содержимое всех сайтов"
        if !strong.isEmpty { why += "; права: " + strong.map(permissionName).joined(separator: ", ") }
        why += "."
        if !fromStore { why += " Установлено не из магазина расширений — так ставятся рекламные и шпионские расширения." }
        return ThreatFinding(id: "ext.\(browser).\(id)", level: level, title: "\(browser): расширение «\(name)»",
                             location: "версия \(m["version"] as? String ?? "?")", excerpt: id, why: why,
                             fix: "Если расширение не ваше или не нужно: \(browser) → меню → «Расширения» → «Удалить». Затем смените пароли сайтов, где вы входили.",
                             reveal: dir)
    }

    static func permissionName(_ p: String) -> String {
        ["cookies": "cookie", "webRequest": "перехват запросов", "webRequestBlocking": "блокировка запросов", "debugger": "отладка вкладок",
         "proxy": "прокси", "nativeMessaging": "связь с программами Mac", "management": "управление расширениями", "history": "история",
         "clipboardRead": "чтение буфера обмена", "desktopCapture": "запись экрана"][p] ?? p
    }

    /// "__MSG_appName__" → the text from _locales/<locale>/messages.json.
    static func localized(_ name: String, dir: String, defaultLocale: String?) -> String {
        guard name.hasPrefix("__MSG_"), name.hasSuffix("__") else { return name }
        let key = String(name.dropFirst(6).dropLast(2)).lowercased()
        for loc in ["ru", defaultLocale ?? "en", "en", "en_US"] {
            guard let data = FileManager.default.contents(atPath: "\(dir)/_locales/\(loc)/messages.json"),
                  let msgs = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            for (k, v) in msgs where k.lowercased() == key {
                if let text = (v as? [String: Any])?["message"] as? String { return text }
            }
        }
        return name
    }
}

import AppKit

/// Steps Mole only does in a real terminal: anything that needs `sudo`, and
/// uninstall confirmation (Mole refuses to take it from a script on purpose).
/// The password is typed by the user into sudo in Terminal; this app never sees it.
enum TerminalLauncher {
    static let previewKey = "systemPreviewOpenedAt"

    static var systemPreviewRecently: Bool {
        let t = UserDefaults.standard.double(forKey: previewKey)
        return t > 0 && Date().timeIntervalSince1970 - t < 30 * 60
    }

    static var mo: String { Mole.path ?? "/opt/homebrew/bin/mo" }

    static func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    static func systemPreview() {
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: previewKey)
        run(name: "mole-system-preview", body: """
        echo "Mole: предпросмотр очистки вместе с системными кэшами. Ничего не удаляется."
        echo "sudo спросит пароль администратора: вводите его здесь, в Терминале."
        echo
        sudo -v && \(quote(mo)) clean --dry-run
        """)
    }

    static func systemClean(excluding paths: [String]) {
        _ = try? Whitelist.ensureProtected()
        let list = paths.filter(Whitelist.canExclude).joined(separator: "\n")
        run(name: "mole-system-clean", body: """
        WL="$HOME/.config/mole/whitelist"
        BK="$HOME/Library/Application Support/MoleGUI/whitelist.terminal-backup"
        restore() { if [ -f "$BK" ]; then cat "$BK" > "$WL"; rm -f "$BK"; fi; }
        trap restore EXIT HUP INT TERM
        mkdir -p "$(dirname "$BK")"
        cp "$WL" "$BK" || exit 1
        cat >> "$WL" <<'MOLEGUI_EOF'
        \(Whitelist.tempMarker)
        \(list)
        MOLEGUI_EOF
        echo "Проверяю, что снятое в приложении не попадёт в очистку…"
        \(quote(mo)) clean --dry-run < /dev/null > /dev/null 2>&1
        LEDGER="$HOME/.config/mole/clean-list.txt"
        while IFS= read -r p; do
            [ -z "$p" ] && continue
            if grep -F -q -- "$p" "$LEDGER" 2>/dev/null; then
                echo "Остановлено: Mole всё равно удалил бы $p. Ничего не удалено."
                exit 1
            fi
        done <<'MOLEGUI_LIST'
        \(list)
        MOLEGUI_LIST
        echo "Mole: полная очистка, включая системные кэши."
        echo "Снятые в приложении галочки и защищённые папки добавлены в белый список на время запуска."
        echo "Mole спросит пароль администратора (Enter) или пропустит системную часть (Пробел)."
        echo
        \(quote(mo)) clean
        """)
    }

    static func uninstall(name: String, dataFlag: String?) {
        let flag = dataFlag.map { " " + $0 } ?? ""
        run(name: "mole-uninstall", body: """
        echo "Mole: удаление программы \(quote(name))."
        echo "Mole покажет список файлов. Enter — подтвердить, Esc — отменить."
        echo "Файлы уходят в Корзину. Если нужен пароль администратора, его спросит sudo здесь."
        echo
        \(quote(mo)) uninstall\(flag) \(quote(name))
        """)
    }

    static func optimize() {
        run(name: "mole-optimize", body: """
        echo "Mole: обслуживание macOS (mo optimize)."
        echo "Часть задач требует пароль администратора: sudo спросит его здесь."
        echo
        \(quote(mo)) optimize
        """)
    }

    static func slim() {
        run(name: "mole-slim", body: """
        echo "Mole: удаление кода для Intel из универсальных программ (mo slim)."
        echo "Отметьте программы Пробелом и нажмите Enter. Оригиналы уходят в Корзину. Перед этим закройте эти программы."
        echo
        \(quote(mo)) slim
        """)
    }

    static func brewUpgrade(name: String, cask: Bool) {
        run(name: "brew-upgrade", body: """
        echo "Homebrew: обновление \(quote(name)). Если нужен пароль администратора, его спросит sudo здесь."
        echo
        brew upgrade \(cask ? "--cask " : "")\(quote(name))
        """)
    }

    static func installMole() {
        run(name: "mole-install", body: "brew install mole")
    }

    /// Intel Macs (Homebrew's .pkg is for Apple Silicon only): Homebrew's own install script, then Mole.
    /// The script asks for the administrator password here, in Terminal; the app never sees it.
    static func installHomebrewAndMole() {
        run(name: "homebrew-install", body: """
        echo "Установка Homebrew официальным скриптом с github.com/Homebrew/install."
        echo "Пароль администратора спросит установщик здесь, в Терминале. Mole GUI его не видит."
        echo
        /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)" && brew install mole
        """)
    }

    private static func run(name: String, body: String) {
        let dir = Whitelist.supportDir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name + ".command")
        let script = "#!/bin/bash\nclear\nexport PATH=\"/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:$HOME/.local/bin:$PATH\"\n" + body + "\necho\necho \"Готово. Окно Терминала можно закрыть.\"\n"
        do {
            try script.write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        } catch {
            NSLog("MoleGUI: cannot write \(url.path): \(error)")
            return
        }
        // Developer check: write the script without opening Terminal.
        if ProcessInfo.processInfo.environment["MOLEGUI_WRITE_ONLY"] == "1" { return }
        let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
        NSWorkspace.shared.open([url], withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
    }
}

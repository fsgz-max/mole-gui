import Foundation

/// Sizes the way Mole and Finder count them: decimal units (1 GB = 1 000 000 000 bytes).
enum Fmt {
    static func bytes(_ value: Int64) -> String {
        let v = Double(max(value, 0))
        let units: [(Double, String)] = [(1e12, "ТБ"), (1e9, "ГБ"), (1e6, "МБ"), (1e3, "КБ")]
        for (scale, name) in units where v >= scale {
            let x = v / scale
            let digits = x >= 100 ? 0 : (x >= 10 ? 1 : (scale >= 1e9 ? 2 : 1))
            return number(x, digits: digits) + " " + name
        }
        return "\(Int64(v)) Б"
    }

    static func number(_ x: Double, digits: Int) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "ru_RU")
        f.minimumFractionDigits = digits
        f.maximumFractionDigits = digits
        f.numberStyle = .decimal
        return f.string(from: NSNumber(value: x)) ?? String(format: "%.\(digits)f", x)
    }

    static func percent(_ x: Double) -> String {
        number(x, digits: x < 10 ? 1 : 0) + " %"
    }

    /// Russian plural: plural(5, "объект", "объекта", "объектов")
    static func plural(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        let n10 = n % 10, n100 = n % 100
        let word: String
        if n10 == 1 && n100 != 11 { word = one }
        else if (2...4).contains(n10) && !(12...14).contains(n100) { word = few }
        else { word = many }
        return "\(n) \(word)"
    }

    static func items(_ n: Int) -> String { plural(n, "объект", "объекта", "объектов") }

    /// Parses Mole's human sizes: "2.14GB", "13.0MB", "4KB", "0B", "207.3KB".
    static func parseMoleSize(_ text: String) -> Int64? {
        let s = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "+", with: "")
        let units: [(String, Double)] = [("TB", 1e12), ("GB", 1e9), ("MB", 1e6), ("KB", 1e3), ("B", 1)]
        for (suffix, scale) in units where s.hasSuffix(suffix) {
            let num = s.dropLast(suffix.count).trimmingCharacters(in: .whitespaces)
            guard let d = Double(num) else { return nil }
            return Int64(d * scale)
        }
        return nil
    }

    static func shortPath(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    static func time(_ seconds: Double) -> String {
        if seconds < 60 { return "\(Int(seconds)) с" }
        return "\(Int(seconds) / 60) мин \(Int(seconds) % 60) с"
    }
}

enum Ansi {
    /// Strips colour codes, cursor moves and carriage-return redraws from Mole's output.
    static func strip(_ s: String) -> String {
        var out = s
        if let re = try? NSRegularExpression(pattern: "\u{1B}\\[[0-9;?]*[ -/]*[@-~]|\u{1B}[()][A-Za-z0-9]|\u{1B}[=>]") {
            out = re.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: "")
        }
        if let idx = out.lastIndex(of: "\r") { out = String(out[out.index(after: idx)...]) }
        return out
    }
}

extension String {
    /// Text from a C buffer (stops at the first zero byte).
    init(cBuffer buf: [CChar]) {
        let bytes = buf.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        self = String(decoding: bytes, as: UTF8.self)
    }
}

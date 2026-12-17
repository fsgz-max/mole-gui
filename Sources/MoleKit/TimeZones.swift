import SwiftUI

/// One time zone of the world list: the tz identifier with a city and a country in the interface language.
struct WorldZone: Identifiable, Hashable {
    let id: String              // "Asia/Tokyo"
    let city: String            // "Токио" (ICU exemplar city)
    let cityEN: String          // "Tokyo", from the identifier, for search
    let country: String         // "Япония"
    let countryEN: String
    let region: String          // "Asia"
    var offset: Int { TimeZone(identifier: id)?.secondsFromGMT() ?? 0 }
}

enum WorldZones {
    static let regions = ["Europe", "Asia", "America", "Africa", "Australia", "Pacific", "Atlantic", "Indian", "Antarctica", "Arctic"]

    static func regionName(_ r: String) -> String {
        ["Europe": "Европа", "Asia": "Азия", "America": "Америка", "Africa": "Африка", "Australia": "Австралия",
         "Pacific": "Тихий океан", "Atlantic": "Атлантика", "Indian": "Индийский океан", "Antarctica": "Антарктида",
         "Arctic": "Арктика", "UTC": "UTC"][r] ?? r
    }

    static var language: String { Bundle.main.preferredLocalizations.first ?? "ru" }

    /// Every zone macOS knows from /usr/share/zoneinfo/zone.tab (one per place, no old aliases), plus UTC.
    static let all: [WorldZone] = {
        let locale = Locale(identifier: language)
        let en = Locale(identifier: "en")
        var country: [String: String] = [:]
        if let tab = try? String(contentsOfFile: "/usr/share/zoneinfo/zone.tab", encoding: .utf8) {
            for line in tab.split(separator: "\n") where !line.hasPrefix("#") {
                let f = line.split(separator: "\t")
                if f.count >= 3 { country[String(f[2])] = String(f[0]) }
            }
        }
        let ids = country.isEmpty ? TimeZone.knownTimeZoneIdentifiers : Array(country.keys)
        let f = DateFormatter()
        f.locale = locale
        f.dateFormat = "VVV"
        var out: [WorldZone] = []
        for id in ids {
            guard let tz = TimeZone(identifier: id), let region = id.split(separator: "/").first.map(String.init),
                  regions.contains(region) else { continue }
            f.timeZone = tz
            let cityEN = String(id.split(separator: "/").last ?? "").replacingOccurrences(of: "_", with: " ")
            var city = f.string(from: Date())
            if city.isEmpty || city.contains("Неизвест") || city.contains("Unknown") { city = cityEN }
            let cc = country[id] ?? ""
            out.append(WorldZone(id: id, city: city, cityEN: cityEN,
                                 country: cc.isEmpty ? "" : (locale.localizedString(forRegionCode: cc) ?? cc),
                                 countryEN: cc.isEmpty ? "" : (en.localizedString(forRegionCode: cc) ?? cc), region: region))
        }
        out.append(WorldZone(id: "UTC", city: "UTC", cityEN: "UTC", country: language == "en" ? "Coordinated Universal Time" : "Всемирное координированное время",
                             countryEN: "Coordinated Universal Time", region: "UTC"))
        return out.sorted { ($0.offset, $0.city) < ($1.offset, $1.city) }
    }()

    static func zone(_ id: String) -> WorldZone? { all.first { $0.id == id } }

    /// "UTC+3", "UTC+5:30", "UTC−4", "UTC".
    static func offsetText(_ seconds: Int) -> String {
        if seconds == 0 { return "UTC" }
        let sign = seconds > 0 ? "+" : "−"
        let m = abs(seconds) / 60
        return "UTC" + sign + (m % 60 == 0 ? "\(m / 60)" : String(format: "%d:%02d", m / 60, m % 60))
    }

    /// Difference from this Mac's clock: "+2 ч", "−7 ч 30 мин", "" when the same.
    static func difference(_ seconds: Int) -> String {
        let d = seconds - TimeZone.current.secondsFromGMT()
        if d == 0 { return "" }
        let m = abs(d) / 60
        let en = language == "en"
        let text = m % 60 == 0 ? "\(m / 60) \(en ? "h" : "ч")" : "\(m / 60) \(en ? "h" : "ч") \(m % 60) \(en ? "min" : "мин")"
        return (d > 0 ? "+" : "−") + text
    }

    /// Name shown in the clock popup: the user's own name, else the city.
    static func title(_ id: String, custom: [String: String]) -> String {
        if let c = custom[id], !c.trimmingCharacters(in: .whitespaces).isEmpty { return c }
        return zone(id)?.city ?? id
    }

    /// City or country in either language, the identifier, or the offset ("+3", "utc+5:30", "−4").
    static func matches(_ z: WorldZone, _ query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        if q.isEmpty { return true }
        let off = offsetText(z.offset).lowercased()
        let qOff = q.replacingOccurrences(of: "-", with: "−").replacingOccurrences(of: "gmt", with: "utc")
        if qOff.first == "+" || qOff.first == "−" { return off == "utc" + qOff }
        if qOff.hasPrefix("utc") && qOff.count > 3 { return off == qOff }
        return [z.city, z.cityEN, z.country, z.countryEN, z.id].contains { $0.lowercased().contains(q) }
    }

    static func time(_ date: Date, _ id: String) -> String {
        let f = DateFormatter()
        f.timeZone = TimeZone(identifier: id)
        f.locale = Locale(identifier: language)
        f.dateFormat = "HH:mm, EE"
        return f.string(from: date)
    }
}

/// «Часы и пояса»: the clock in the menu bar, the chosen zones and the whole world to pick from.
struct TimeZoneSettings: View {
    @EnvironmentObject var settings: MonitorSettings
    @UIState private var query = ""
    @UIState private var region = "all"
    @UIState private var renaming: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Card {
                HStack(spacing: 16) {
                    Text("Часы в строке меню").font(.headline)
                    Spacer()
                    Toggle("Дата", isOn: $settings.clockDate).toggleStyle(.switch)
                    Toggle("Секунды", isOn: $settings.clockSeconds).toggleStyle(.switch)
                }
            }
            TimelineView(.everyMinute) { ctx in
                HStack(alignment: .top, spacing: 14) {
                    chosen(ctx.date).frame(width: 430)
                    world(ctx.date)
                }
            }
        }
    }

    // MARK: Chosen zones

    func chosen(_ now: Date) -> some View {
        Card(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Мои часовые пояса").font(.headline)
                    Text("Показываются в окне часов в строке меню. Карандаш — своё название, стрелки — порядок.")
                        .font(.caption).foregroundStyle(Theme.secondary)
                }
                .padding(14)
                Divider().overlay(Theme.raised)
                if settings.zones.isEmpty {
                    Text("Пока пусто: добавьте города из списка справа.").foregroundStyle(Theme.secondary).padding(14)
                }
                ForEach(Array(settings.zones.enumerated()), id: \.element) { i, id in
                    let z = WorldZones.zone(id)
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            if renaming == id {
                                TextField(z?.city ?? id, text: Binding(
                                    get: { settings.zoneNames[id] ?? "" },
                                    set: { settings.zoneNames[id] = $0.isEmpty ? nil : $0 }))
                                    .textFieldStyle(.roundedBorder).font(.system(size: 13))
                                    .onSubmit { renaming = nil }
                            } else {
                                HStack(spacing: 6) {
                                    Text(verbatim: WorldZones.title(id, custom: settings.zoneNames)).font(.system(size: 13.5, weight: .semibold))
                                    if settings.zoneNames[id] != nil, let city = z?.city {
                                        Text(verbatim: "(\(city))").font(.caption).foregroundStyle(Theme.tertiary)
                                    }
                                }
                            }
                            Text([z?.country ?? "", WorldZones.offsetText(z?.offset ?? 0), WorldZones.difference(z?.offset ?? 0)]
                                .filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(Theme.secondary).lineLimit(1)
                        }
                        Spacer()
                        Text(WorldZones.time(now, id)).font(.callout.monospacedDigit())
                        Button { renaming = renaming == id ? nil : id } label: {
                            Image(systemName: renaming == id ? "checkmark" : "pencil")
                        }
                        .buttonStyle(.plain).help(renaming == id ? "Готово" : "Своё название")
                        Button { move(i, -1) } label: { Image(systemName: "chevron.up") }.accessibilityLabel(Text("Выше")).buttonStyle(.plain).disabled(i == 0)
                        Button { move(i, 1) } label: { Image(systemName: "chevron.down") }.accessibilityLabel(Text("Ниже")).buttonStyle(.plain).disabled(i == settings.zones.count - 1)
                        Button { remove(id) } label: { Image(systemName: "minus.circle.fill").foregroundStyle(Theme.danger) }.accessibilityLabel(Text("Убрать"))
                            .buttonStyle(.plain).help("Убрать")
                    }
                    .padding(.horizontal, 14).padding(.vertical, 6)
                }
                Spacer(minLength: 0)
            }
        }
    }

    func move(_ i: Int, _ by: Int) {
        let j = i + by
        guard settings.zones.indices.contains(j) else { return }
        settings.zones.swapAt(i, j)
    }

    func remove(_ id: String) {
        settings.zones.removeAll { $0 == id }
        settings.zoneNames[id] = nil
    }

    // MARK: The whole world

    func world(_ now: Date) -> some View {
        let list = WorldZones.all.filter { (region == "all" || $0.region == region) && WorldZones.matches($0, query) }
        return Card(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Все часовые пояса мира").font(.headline)
                        Spacer()
                        Text("\(list.count) из \(WorldZones.all.count)").font(.caption.monospacedDigit()).foregroundStyle(Theme.secondary)
                    }
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Theme.tertiary)
                        TextField("Город, страна или смещение (+3, UTC+5:30)", text: $query).textFieldStyle(.plain)
                        if !query.isEmpty {
                            Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }.accessibilityLabel(Text("Очистить поиск")).buttonStyle(.plain).foregroundStyle(Theme.tertiary)
                        }
                    }
                    .padding(8).background(RoundedRectangle(cornerRadius: 8).fill(Theme.raised))
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            chip("all", "Все")
                            ForEach(WorldZones.regions + ["UTC"], id: \.self) { chip($0, WorldZones.regionName($0)) }
                        }
                    }
                }
                .padding(14)
                Divider().overlay(Theme.raised)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(list) { z in row(z, now) }
                        if list.isEmpty {
                            Text("Ничего не найдено").foregroundStyle(Theme.secondary).padding(14)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .frame(height: 440)
            }
        }
    }

    func chip(_ id: String, _ title: String) -> some View {
        Button { region = id } label: { Text(loc: title) }
            .buttonStyle(PillButtonStyle(tint: MonitorModule.clock.color, prominent: region == id))
            .controlSize(.small)
    }

    func row(_ z: WorldZone, _ now: Date) -> some View {
        let on = settings.zones.contains(z.id)
        return HStack(spacing: 10) {
            Text(WorldZones.offsetText(z.offset)).font(.caption.monospacedDigit()).foregroundStyle(Theme.secondary)
                .frame(width: 74, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: z.city).font(.system(size: 13))
                Text(verbatim: [z.country, z.city == z.cityEN ? "" : z.cityEN].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(Theme.tertiary).lineLimit(1)
            }
            Spacer()
            Text(WorldZones.time(now, z.id)).font(.callout.monospacedDigit()).foregroundStyle(Theme.text)
            Button {
                if on { remove(z.id) } else { settings.zones.append(z.id) }
            } label: {
                Image(systemName: on ? "checkmark.circle.fill" : "plus.circle").font(.system(size: 16))
                    .foregroundStyle(on ? Theme.ok : Theme.secondary)
            }
            .buttonStyle(.plain).help(on ? "Убрать" : "Добавить")
        }
        .padding(.horizontal, 14).padding(.vertical, 5)
        .contentShape(Rectangle())
    }
}

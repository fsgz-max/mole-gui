import SwiftUI

/// «Оптимизация» → memory: what «занято» means right now, who uses it, and what actually helps.
struct MemoryOverviewCard: View {
    @EnvironmentObject var model: OptimizeModel

    var body: some View {
        let m = model.memory
        let v = MemoryDoctor.verdict(m)
        let tint = v.level == 0 ? Screen.clean.tint : (v.level == 1 ? Theme.warning : Theme.danger)
        Card {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Label("Оперативная память", systemImage: "memorychip").font(.headline).labelStyle(TileLabelStyle(tint: Screen.optimize.tint))
                    Text(loc: v.title).font(.headline).foregroundStyle(tint)
                    Spacer()
                    chip("Давление: \(MemoryDoctor.pressureName(m.pressure))", tint)
                    chip("Своп \(Fmt.bytes(Int64(m.swapUsed)))", m.swapUsed > 1_000_000_000 ? Theme.warning : Theme.secondary)
                    chip("Без перезагрузки \(SystemClock.uptimeText())", Theme.secondary)
                    Button { model.refreshMemory() } label: { Image(systemName: "arrow.clockwise") }.buttonStyle(.plain)
                        .help("Обновить").accessibilityLabel(Text("Обновить"))
                }
                bar(m)
                HStack(alignment: .top, spacing: 18) {
                    legend(PopupColor.blue, "Программы", m.app, "С чем программы работают прямо сейчас.")
                    legend(PopupColor.orange, "Система", m.wired, "Ядро macOS и драйверы. Освободить нельзя.")
                    legend(PopupColor.pink, "Сжатая", m.compressed,
                           m.compressedOriginal > 0 ? "Данные фоновых программ: \(Fmt.bytes(Int64(m.compressedOriginal))) ужато сюда." : "Данные фоновых программ, ужатые вместо диска.")
                    legend(Color(hex: 0x5D7A99), "Кэш файлов", m.cached, "Недавние файлы. Не входит в «занято»: macOS отдаст его сразу.")
                    legend(PopupColor.track, "Свободно", m.total > m.used + m.cached ? m.total - m.used - m.cached : 0, "Совсем пустая память.")
                }
                MoreInfo(text: Text(v.text), title: "Почему столько занято")
            }
        }
    }

    func chip(_ text: String, _ color: Color) -> some View {
        Text(text).font(.caption.weight(.semibold)).foregroundStyle(color)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Capsule().fill(Theme.raised))
    }

    /// The whole RAM as one strip: «занято» is the first three parts.
    func bar(_ m: MemorySample) -> some View {
        let t = Double(max(m.total, 1))
        let parts: [(Color, UInt64)] = [(PopupColor.blue, m.app), (PopupColor.orange, m.wired), (PopupColor.pink, m.compressed),
                                        (Color(hex: 0x5D7A99), m.cached)]
        return VStack(alignment: .leading, spacing: 4) {
            GeometryReader { g in
                HStack(spacing: 2) {
                    ForEach(Array(parts.enumerated()), id: \.offset) { _, p in
                        Rectangle().fill(p.0).frame(width: max(0, g.size.width * Double(p.1) / t - 2))
                    }
                    Rectangle().fill(PopupColor.track)
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(alignment: .leading) {
                    // Where «занято» ends.
                    Rectangle().fill(Theme.strong).frame(width: 2, height: 30)
                        .offset(x: g.size.width * Double(m.used) / t - 1)
                }
            }
            .frame(height: 22)
            HStack {
                Text("занято \(Int(m.usedPercent.rounded())) % · \(Fmt.bytes(Int64(m.used)))")
                Spacer()
                Text("всего \(Fmt.bytes(Int64(m.total)))")
            }
            .font(.caption.monospacedDigit()).foregroundStyle(Theme.secondary)
        }
    }

    func legend(_ color: Color, _ title: String, _ bytes: UInt64, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 10)
                Text(loc: title).font(.callout.weight(.semibold))
            }
            Text(Fmt.bytes(Int64(bytes))).font(.system(size: 17, weight: .bold)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(Text(loc: note))
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text(loc: note))
    }
}

struct MemoryConsumersCard: View {
    @EnvironmentObject var model: OptimizeModel
    @UIState private var target: MemoryConsumer?
    @UIState private var force = false

    var body: some View {
        let total = Double(max(model.memory.total, 1))
        Card(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Label("Кто занимает память", systemImage: "chart.bar.doc.horizontal").font(.headline).labelStyle(TileLabelStyle(tint: Screen.optimize.tint))
                    Spacer()
                    if model.consumersLoading { ProgressView().controlSize(.small) }
                }
                .padding(14)
                Text("Программа вместе со всеми её процессами: вкладками, расширениями, помощниками. Закрыть можно обычные программы; системные части macOS — нет.")
                    .font(.caption).foregroundStyle(Theme.secondary).padding(.horizontal, 14).padding(.bottom, 10)
                Divider().overlay(Theme.line)
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(model.consumers.prefix(25)) { c in row(c, total) }
                    }
                    .padding(6)
                }
                .frame(height: 430)
            }
        }
        .alert(force ? "Завершить «\(target?.name ?? "")» принудительно?" : "Закрыть «\(target?.name ?? "")»?",
               isPresented: Binding(get: { target != nil }, set: { if !$0 { target = nil } })) {
            Button(force ? "Завершить" : "Закрыть", role: .destructive) { if let t = target { model.close(t, force: force) }; target = nil }
            Button("Отмена", role: .cancel) { target = nil }
        } message: {
            Text(force ? "Несохранённые документы пропадут." : "Как ⌘Q: программа может спросить, сохранить ли документы. Освободится около \(Fmt.bytes(Int64(target?.bytes ?? 0))).")
        }
    }

    func row(_ c: MemoryConsumer, _ total: Double) -> some View {
        HStack(spacing: 10) {
            Group {
                if let p = c.bundlePath { Image(nsImage: NSWorkspace.shared.icon(forFile: p)).resizable() }
                else { Image(systemName: c.system ? "gearshape.2" : "terminal").resizable().scaledToFit().padding(3).foregroundStyle(Theme.secondary) }
            }
            .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: c.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    if c.pids.count > 1 {
                        Text("\(c.pids.count) проц.").font(.caption2).foregroundStyle(Theme.tertiary)
                    }
                    if c.system { Text(c.apple ? "macOS" : "служба").font(.caption2.weight(.semibold)).foregroundStyle(Theme.tertiary) }
                }
                if let note = c.protectedReason.map({ "защищено: " + $0 }) ?? c.note {
                    Text(loc: note).font(.caption).foregroundStyle(c.protectedReason != nil ? Theme.warning : Theme.secondary).lineLimit(2)
                }
                GeometryReader { g in
                    Capsule().fill(Screen.optimize.tint.opacity(0.7)).frame(width: max(3, g.size.width * Double(c.bytes) / total))
                }
                .frame(height: 4)
            }
            Spacer(minLength: 8)
            Text(Fmt.bytes(Int64(c.bytes))).font(.system(size: 13, weight: .semibold, design: .rounded)).monospacedDigit()
                .frame(width: 76, alignment: .trailing)
            if c.closable {
                Button("Закрыть") { force = false; target = c }.buttonStyle(PillButtonStyle(tint: Screen.optimize.tint)).controlSize(.small)
            } else {
                Spacer().frame(width: 74)
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .contextMenu {
            if c.closable {
                Button("Закрыть") { force = false; target = c }
                Button("Завершить принудительно…") { force = true; target = c }
            }
            if let p = c.bundlePath { Button("Показать в Finder") { revealInFinder(p) } }
        }
    }
}

struct MemoryAdviceCard: View {
    @EnvironmentObject var model: OptimizeModel

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Label("Что поможет", systemImage: "lightbulb").font(.headline).labelStyle(TileLabelStyle(tint: Screen.optimize.tint))
                Button { model.openFree() } label: {
                    Label("Освободить память…", systemImage: "bolt.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(PillButtonStyle(tint: Screen.optimize.tint, prominent: true))
                Text("Закроет все лишние программы разом — вы выберете, какие. Система и системные утилиты остаются.")
                    .font(.caption).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                ForEach(model.advice) { a in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: a.kind == .warn ? "exclamationmark.triangle.fill" : (a.kind == .tip ? "hand.point.right.fill" : "info.circle"))
                            .foregroundStyle(a.kind == .warn ? Theme.warning : (a.kind == .tip ? Screen.optimize.tint : Theme.tertiary))
                            .frame(width: 18)
                        Text(a.text).font(.callout).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
                Divider().overlay(Theme.line)
                VStack(alignment: .leading, spacing: 8) {
                    Button { model.purge() } label: {
                        Label(model.purging ? "Сбрасываю…" : "Сбросить кэш файлов", systemImage: "wind")
                    }
                    .buttonStyle(PillButtonStyle(tint: Screen.optimize.tint))
                    .disabled(model.purging)
                    Text("«Занято» почти не изменится. Пароль спросит сама macOS.")
                        .font(.caption).foregroundStyle(Theme.tertiary)
                    MoreInfo(text: Text("Команда purge очищает только кэш файлов (сейчас \(Fmt.bytes(Int64(model.memory.cached)))). Он не входит в «занято», и macOS сама отдаёт его программам, поэтому цифра «занято» почти не изменится. Нужен пароль администратора — его спросит сама macOS."))
                }
            }
        }
    }
}

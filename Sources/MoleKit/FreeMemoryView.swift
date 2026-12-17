import SwiftUI

/// The «Освободить память» window over the Optimize screen: plan → closing → result.
struct FreeMemoryPanel: View {
    @EnvironmentObject var model: OptimizeModel

    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
                .onTapGesture { if model.freeStage == .plan { model.closeFreePanel() } }
            VStack(alignment: .leading, spacing: 16) {
                header
                switch model.freeStage {
                case .plan: plan
                case let .closing(waiting, timedOut): closing(waiting, timedOut)
                case .purging: progress("Сбрасываю кэш файлов. Если macOS спросит пароль администратора, введите его в её окне.")
                case let .done(before, after, closed, purge): done(before, after, closed, purge)
                }
            }
            .padding(24)
            .frame(width: 640)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(hex: 0x241A08)))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.raised))
            .shadow(radius: 30)
        }
    }

    var header: some View {
        HStack(spacing: 14) {
            AppIconTile(symbol: "memorychip", tint: Screen.optimize.tint, size: 48)
            VStack(alignment: .leading, spacing: 3) {
                Text("Освободить память").font(.title2.bold())
                Text("Закрою отмеченное. Система, Finder, системные утилиты и защита Mac не трогаются.")
                    .font(.callout).foregroundStyle(Theme.secondary)
            }
        }
    }

    // MARK: Plan

    var plan: some View {
        let m = model.memory
        let bytes = model.freeSelectedBytes
        return VStack(alignment: .leading, spacing: 14) {
            if model.freeItems.isEmpty {
                if model.consumersLoading { Spinner(label: "Смотрю, что запущено…") }
                else { Text("Закрывать нечего: открыты только система и защищённые программы.").foregroundStyle(Theme.secondary) }
            } else {
                let list = VStack(alignment: .leading, spacing: 10) {
                    section(.app, "Программы")
                    section(.menuBar, "Программы в строке меню")
                    section(.background, "Фоновые процессы: macOS запустит их снова, когда понадобятся")
                }
                if model.freeItems.count <= 7 {
                    list
                } else {
                    ScrollView { list }.frame(height: 330)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                Toggle(isOn: $model.freePurge) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Ещё сбросить кэш файлов (purge)")
                        Text("Освободит \(Fmt.bytes(Int64(m.cached))) кэша. Нужен пароль администратора: его спросит macOS в своём окне, приложение пароль не видит.")
                            .font(.caption).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Toggle("Запомнить, что не закрывать в следующий раз", isOn: $model.freeRemember)
            }
            .toggleStyle(.checkbox)
            VStack(alignment: .leading, spacing: 4) {
                Text("Закроется \(Fmt.plural(model.freeSelected.count, "программа", "программы", "программ")), освободится около \(Fmt.bytes(Int64(bytes))).")
                    .font(.callout.weight(.semibold))
                Text("Занято станет примерно \(FreeMemory.estimatePercent(m, freeing: bytes)) % (сейчас \(Int(m.usedPercent.rounded())) %). Остаются система, WindowServer и сама macOS — это 25–35 % памяти, меньше не бывает.")
                    .font(.caption).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                Text("Программы закрываются как по ⌘Q: несохранённое они предложат сохранить.")
                    .font(.caption).foregroundStyle(Theme.secondary)
            }
            HStack {
                Spacer()
                Button("Отмена") { model.closeFreePanel() }.keyboardShortcut(.cancelAction).buttonStyle(PillButtonStyle())
                Button("Закрыть и освободить") { model.runFree() }
                    .buttonStyle(PillButtonStyle(tint: Screen.optimize.tint, prominent: true))
                    .disabled(model.freeSelected.isEmpty && !model.freePurge)
            }
        }
    }

    @ViewBuilder
    func section(_ kind: FreeItem.Kind, _ title: String) -> some View {
        let items = model.freeItems.filter { $0.kind == kind }
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(loc: title).font(.caption.weight(.semibold)).foregroundStyle(Theme.secondary)
                ForEach(items) { item in row(item) }
            }
        }
    }

    func row(_ item: FreeItem) -> some View {
        let on = model.freeChecked.contains(item.id)
        return HStack(spacing: 10) {
            CheckBox(state: on ? .on : .off, tint: Screen.optimize.tint) {
                if on { model.freeChecked.remove(item.id) } else { model.freeChecked.insert(item.id) }
            }
            Group {
                if let p = item.bundlePath { Image(nsImage: NSWorkspace.shared.icon(forFile: p)).resizable() }
                else { Image(systemName: "gearshape.2").resizable().scaledToFit().padding(3).foregroundStyle(Theme.secondary) }
            }
            .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: item.name).font(.system(size: 13, weight: .medium))
                if let w = item.warning { Text(loc: w).font(.caption).foregroundStyle(Theme.warning) }
            }
            Spacer()
            Text(item.bytes > 0 ? Fmt.bytes(Int64(item.bytes)) : "—").font(.callout.monospacedDigit())
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 8).fill(on ? Theme.raised : Theme.hover))
    }

    // MARK: Closing and result

    func progress(_ text: String) -> some View {
        HStack(spacing: 12) {
            ProgressView().controlSize(.small)
            Text(loc: text).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 20)
    }

    func closing(_ waiting: [String], _ timedOut: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if !timedOut {
                progress(waiting.isEmpty ? "Готово, считаю память…" : "Закрываю: " + waiting.joined(separator: ", "))
            } else {
                Label("Ещё открыты: " + waiting.joined(separator: ", "), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.warning)
                Text("Наверное, они спрашивают, сохранить ли документы: посмотрите их окна. Можно завершить их принудительно (несохранённое пропадёт) или продолжить без них.")
                    .font(.callout).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("Продолжить без них") { model.continueFree(force: false) }.buttonStyle(PillButtonStyle())
                    Button("Завершить принудительно") { model.continueFree(force: true) }
                        .buttonStyle(PillButtonStyle(tint: Theme.danger, prominent: true))
                }
            }
        }
    }

    func done(_ before: MemorySample, _ after: MemorySample, _ closed: Int, _ purge: String?) -> some View {
        let freed = Int64(before.used) - Int64(after.used)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text("\(Int(before.usedPercent.rounded())) %").font(.system(size: 34, weight: .bold, design: .rounded)).foregroundStyle(Theme.tertiary)
                Image(systemName: "arrow.right").font(.title2).foregroundStyle(Theme.tertiary)
                Text("\(Int(after.usedPercent.rounded())) %").font(.system(size: 34, weight: .bold, design: .rounded)).foregroundStyle(Theme.ok)
                Text("занято").foregroundStyle(Theme.secondary)
            }
            Text("Закрыто: \(Fmt.plural(closed, "программа", "программы", "программ")). Освободилось \(Fmt.bytes(max(freed, 0))) «занятой» памяти; совсем свободно теперь \(Fmt.bytes(Int64(after.total > after.used + after.cached ? after.total - after.used - after.cached : 0))).")
                .fixedSize(horizontal: false, vertical: true)
            if let purge { Text(loc: purge).foregroundStyle(Theme.text) }
            Text("Через несколько минут «занято» снова немного подрастёт: macOS заполняет свободную память кэшем, чтобы всё открывалось быстрее. Это нормально.")
                .font(.caption).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Готово") { model.closeFreePanel() }.keyboardShortcut(.defaultAction)
                    .buttonStyle(PillButtonStyle(tint: Screen.optimize.tint, prominent: true))
            }
        }
    }
}

import SwiftUI

/// The explicit "yes" before Mole deletes anything: what, how much, and what cannot be undone.
struct CleanConfirmSheet: View {
    @EnvironmentObject var model: CleanModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                AppIconTile(symbol: "trash.fill", tint: Theme.danger, size: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Удалить выбранное?").font(.title2.bold())
                    Text("Mole удалит \(Fmt.bytes(model.selectedBytes)), \(Fmt.items(model.selectedCount))")
                        .foregroundStyle(Theme.secondary)
                }
            }
            VStack(spacing: 0) {
                ForEach(model.selectedCategoriesSummary, id: \.0) { title, bytes in
                    HStack {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Screen.clean.tint)
                        Text(title)
                        Spacer()
                        Text(Fmt.bytes(bytes)).monospacedDigit().fontWeight(.semibold)
                    }
                    .padding(.vertical, 6).padding(.horizontal, 12)
                    Divider().overlay(Theme.hover)
                }
            }
            .background(RoundedRectangle(cornerRadius: 12).fill(Theme.hover))
            VStack(alignment: .leading, spacing: 6) {
                note("flame.fill", Theme.warning, "Файлы удаляются насовсем, не в Корзину. Это кэши и журналы: программы создадут их заново.")
                if model.trashIncluded {
                    note("trash.fill", Theme.warning, "Корзина будет очищена безвозвратно.")
                }
                note("lock.shield.fill", Screen.clean.tint, "Не трогаются: " + Protection.folders.map(\.title).joined(separator: ", ") + ".")
                note("lock.fill", Theme.secondary, "Системные кэши не входят: для них нужен пароль администратора.")
            }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(PillButtonStyle())
                Button("Удалить \(Fmt.bytes(model.selectedBytes))") {
                    dismiss()
                    model.runClean()
                }
                .buttonStyle(PillButtonStyle(tint: Theme.danger, prominent: true))
            }
        }
        .padding(24)
        .frame(width: 540)
        .background(Theme.card)
        .foregroundStyle(Theme.text)
    }

    func note(_ symbol: String, _ tint: Color, _ text: String) -> some View {
        Label { Text(text).font(.callout).foregroundStyle(Theme.text) } icon: {
            Image(systemName: symbol).foregroundStyle(tint)
        }
    }
}

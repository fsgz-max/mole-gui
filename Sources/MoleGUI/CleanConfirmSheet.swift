import SwiftUI

/// The explicit "yes" before Mole deletes anything: what, how much, and what cannot be undone.
struct CleanConfirmSheet: View {
    @EnvironmentObject var model: CleanModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                AppIconTile(symbol: "trash.fill", tint: Color(hex: 0xFF6B6B), size: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Удалить выбранное?").font(.title2.bold())
                    Text("Mole удалит \(Fmt.bytes(model.selectedBytes)), \(Fmt.items(model.selectedCount))")
                        .foregroundStyle(.white.opacity(0.7))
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
                    Divider().overlay(Color.white.opacity(0.06))
                }
            }
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.06)))
            VStack(alignment: .leading, spacing: 6) {
                note("flame.fill", .orange, "Файлы удаляются насовсем, не в Корзину. Это кэши и журналы: программы создадут их заново.")
                if model.trashIncluded {
                    note("trash.fill", .orange, "Корзина будет очищена безвозвратно.")
                }
                note("lock.shield.fill", Screen.clean.tint, "Не трогаются: " + Protection.folders.map(\.title).joined(separator: ", ") + ".")
                note("lock.fill", .white.opacity(0.6), "Системные кэши не входят: для них нужен пароль администратора.")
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
                .buttonStyle(PillButtonStyle(tint: Color(hex: 0xFF6B6B), prominent: true))
            }
        }
        .padding(24)
        .frame(width: 540)
        .background(Color(hex: 0x10241F))
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
    }

    func note(_ symbol: String, _ tint: Color, _ text: String) -> some View {
        Label { Text(text).font(.callout).foregroundStyle(.white.opacity(0.8)) } icon: {
            Image(systemName: symbol).foregroundStyle(tint)
        }
    }
}

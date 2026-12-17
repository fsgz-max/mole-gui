import SwiftUI

struct CategoryDetail: View {
    @EnvironmentObject var model: CleanModel
    let category: CleanCategory
    @UIState private var expanded: Set<String> = []

    var body: some View {
        Card(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                header.padding(16)
                Divider().overlay(Theme.raised)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if !category.rows.isEmpty { moleRows.padding(.horizontal, 16).padding(.vertical, 10) }
                        ForEach(category.groups) { group in
                            GroupRow(group: group, expanded: expanded.contains(group.id)) {
                                if expanded.contains(group.id) { expanded.remove(group.id) } else { expanded.insert(group.id) }
                            }
                            if expanded.contains(group.id) {
                                ForEach(group.items.prefix(300)) { item in ItemRow(item: item, locked: group.toolRoot != nil) }
                                if group.items.count > 300 {
                                    Text("…и ещё \(group.items.count - 300)").font(.caption).foregroundStyle(Theme.tertiary)
                                        .padding(.leading, 64).padding(.vertical, 4)
                                }
                            }
                        }
                    }
                    .padding(.bottom, 10)
                }
            }
        }
    }

    var header: some View {
        HStack(alignment: .top, spacing: 12) {
            AppIconTile(symbol: category.info.symbol, tint: Screen.clean.tint, size: 40)
            VStack(alignment: .leading, spacing: 4) {
                Text(loc: category.info.title).font(.title3.weight(.bold))
                if !category.info.note.isEmpty {
                    Text(category.info.note).font(.callout).foregroundStyle(Theme.secondary)
                }
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(Fmt.bytes(model.bytes(category, selectedOnly: true))).font(.system(size: 22, weight: .bold, design: .rounded))
                Text("из \(Fmt.bytes(model.bytes(category, selectedOnly: false)))").font(.caption).foregroundStyle(Theme.secondary)
            }
        }
    }

    /// What Mole itself reported for this section, in Russian.
    var moleRows: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Что нашёл Mole").font(.caption.weight(.semibold)).foregroundStyle(Theme.tertiary)
            ForEach(category.rows) { row in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: row.kind == .warn ? "exclamationmark.circle" : (row.kind == .ok ? "checkmark.circle" : "circle.dotted"))
                        .font(.caption).foregroundStyle(row.kind == .warn ? Theme.warning : Theme.tertiary)
                    Text(RU.label(row.label)).font(.callout)
                    if !row.detail.isEmpty {
                        Text(RU.detail(row.detail)).font(.callout).foregroundStyle(Theme.secondary)
                    }
                }
            }
        }
    }
}

struct GroupRow: View {
    @EnvironmentObject var model: CleanModel
    let group: CleanGroup
    let expanded: Bool
    let toggleExpand: () -> Void

    var protectedGroup: Bool {
        !group.items.isEmpty && group.items.allSatisfy { Protection.isProtected($0.path) }
    }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: toggleExpand) {
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .bold))
                    .rotationEffect(.degrees(expanded ? 90 : 0)).frame(width: 14)
                    .opacity(group.items.isEmpty ? 0 : 0.7)
            }.buttonStyle(.plain).disabled(group.items.isEmpty)
            CheckBox(state: model.state(group), disabled: protectedGroup) { model.toggle(group) }
            icon
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(group.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if protectedGroup { Label("защищено", systemImage: "lock.fill").font(.caption2).foregroundStyle(Theme.warning) }
                }
                Text(caption).font(.caption).foregroundStyle(Theme.tertiary).lineLimit(1)
            }
            Spacer()
            Button { model.protectForever(group.toolRoot.map { [$0] } ?? group.items.map(\.path)) } label: {
                Image(systemName: "lock.badge.plus")
            }
            .buttonStyle(.plain).foregroundStyle(Theme.tertiary).help("Всегда защищать: добавить в белый список")
            Text(group.items.isEmpty ? "размер покажет Mole" : Fmt.bytes(model.bytes(group, selectedOnly: false)))
                .font(.system(size: 12, weight: .medium, design: .rounded)).monospacedDigit()
                .foregroundStyle(model.state(group) == .off ? Theme.tertiary : Theme.strong)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: toggleExpand)
    }

    var caption: String {
        if let note = group.toolNote { return note }
        return Fmt.items(group.items.count)
    }

    @ViewBuilder var icon: some View {
        if let path = group.bundlePath {
            Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 26, height: 26)
        } else {
            AppIconTile(symbol: group.toolRoot != nil ? "terminal" : "folder.fill", tint: Theme.controlBorder, size: 26)
        }
    }
}

struct ItemRow: View {
    @EnvironmentObject var model: CleanModel
    let item: CleanItem
    let locked: Bool

    var body: some View {
        let protected = Protection.isProtected(item.path)
        let included = model.isIncluded(item)
        HStack(spacing: 8) {
            CheckBox(state: included ? .on : .off, disabled: locked || protected) { model.toggle(item) }
                .help(locked ? "Эта группа чистится целиком" : "")
            Text(Fmt.shortPath(item.path)).font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(included ? Theme.text : Theme.tertiary).lineLimit(1).truncationMode(.middle)
            if protected { Image(systemName: "lock.fill").font(.caption2).foregroundStyle(Theme.warning) }
            if item.countedUnder != nil {
                Text("учтено выше").font(.caption2).foregroundStyle(Theme.tertiary)
            }
            Spacer()
            Text(Fmt.bytes(item.size)).font(.system(size: 11.5, design: .rounded)).monospacedDigit()
                .foregroundStyle(included ? Theme.secondary : Theme.tertiary.opacity(0.7))
            Button { revealInFinder(item.path) } label: { Image(systemName: "magnifyingglass").font(.caption) }.accessibilityLabel(Text("Показать в Finder"))
                .buttonStyle(.plain).foregroundStyle(Theme.tertiary).help("Показать в Finder")
            if !protected && !locked {
                Button { model.protectForever([item.path]) } label: { Image(systemName: "lock.badge.plus").font(.caption) }.accessibilityLabel(Text("Защищать всегда"))
                    .buttonStyle(.plain).foregroundStyle(Theme.tertiary).help("Всегда защищать: добавить в белый список")
            }
        }
        .padding(.leading, 64).padding(.trailing, 16).padding(.vertical, 3)
    }
}

import MiscKitCore
import SwiftUI

struct GitHubTagsView: View {
    let store: GitHubStarsStore
    let onOpenRepo: (Int64) -> Void
    let showNotice: (String) -> Void
    let showError: (String) -> Void

    private enum Filter: String, CaseIterable, Hashable {
        case all, used, unused

        var title: String {
            switch self {
            case .all: return L10n.GitHubStars.tagsFilterAll
            case .used: return L10n.GitHubStars.tagsFilterUsed
            case .unused: return L10n.GitHubStars.tagsFilterUnused
            }
        }
    }

    private struct EditorContext: Identifiable {
        let id = UUID()
        let tag: GitHubStarTag?
    }

    private struct AssignContext: Identifiable {
        let id = UUID()
        let tagID: UUID
    }

    private enum Confirm: Identifiable {
        case delete(GitHubStarTag)
        case removeFromAll(GitHubStarTag)

        var id: String {
            switch self {
            case .delete(let tag): return "delete-\(tag.id.uuidString)"
            case .removeFromAll(let tag): return "removeAll-\(tag.id.uuidString)"
            }
        }
    }

    @Environment(\.colorScheme) private var scheme
    @State private var searchText = ""
    @State private var filter: Filter = .all
    @State private var sortByUsage = false
    @State private var editorContext: EditorContext?
    @State private var assignContext: AssignContext?
    @State private var confirm: Confirm?

    private var allTags: [GitHubStarTag] { store.userData.tags }

    private var displayedTags: [GitHubStarTag] {
        let needle = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var tags = allTags.filter { tag in
            if !needle.isEmpty, !tag.name.lowercased().contains(needle) { return false }
            let usage = store.tagUsageCount(tag.id)
            switch filter {
            case .all: return true
            case .used: return usage > 0
            case .unused: return usage == 0
            }
        }
        if sortByUsage {
            tags.sort { lhs, rhs in
                let l = store.tagUsageCount(lhs.id)
                let r = store.tagUsageCount(rhs.id)
                if l != r { return l > r }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
        }
        return tags
    }

    var body: some View {
        VStack(spacing: Layout.Spacing.s) {
            toolbar
                .frame(height: 30)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .sheet(item: $editorContext) { context in
            GitHubTagEditorSheet(store: store, tag: context.tag,
                                 showNotice: showNotice, showError: showError,
                                 onClose: { editorContext = nil })
        }
        .sheet(item: $assignContext) { context in
            GitHubTagAssignSheet(store: store, tagID: context.tagID,
                                 showNotice: showNotice, showError: showError,
                                 onClose: { assignContext = nil })
        }
        .alert(item: $confirm) { item in
            alert(item)
        }
    }

    private var toolbar: some View {
        HStack(spacing: Layout.Spacing.s) {
            GitHubSearchField(placeholder: L10n.GitHubStars.tagsSearch, text: $searchText)
                .frame(width: 190)
            GitHubSegmentedControl(items: Filter.allCases,
                                   title: \.title,
                                   selection: $filter)
            GitHubToolbarButton(title: L10n.GitHubStars.tagsSortUsage,
                                symbol: "arrow.up.arrow.down",
                                isOn: sortByUsage) {
                sortByUsage.toggle()
            }
            Spacer(minLength: Layout.Spacing.s)
            Text(L10n.GitHubStars.tagsTotal(allTags.count))
                .font(Type.meta)
                .foregroundStyle(Theme.textBody)
                .monospacedDigit()
            GitHubPrimaryButton(title: "+ \(L10n.GitHubStars.tagsNew)") {
                editorContext = EditorContext(tag: nil)
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if allTags.isEmpty {
            GitHubEmptyState(symbol: "tag",
                             title: L10n.GitHubStars.tagsEmpty,
                             message: L10n.GitHubStars.tagsEmptyHint,
                             actionTitle: L10n.GitHubStars.tagsNew) {
                editorContext = EditorContext(tag: nil)
            }
            .gitHubSurface()
        } else if displayedTags.isEmpty {
            GitHubEmptyState(symbol: "line.3.horizontal.decrease.circle",
                             title: L10n.GitHubStars.emptyFilteredTitle,
                             actionTitle: L10n.GitHubStars.emptyClearAction) {
                searchText = ""
                filter = .all
            }
            .gitHubSurface()
        } else {
            ScrollView {
                LazyVStack(spacing: Layout.Metric.rowSpacing) {
                    ForEach(displayedTags) { tag in
                        tagRow(tag)
                    }
                }
                .padding(Layout.Spacing.xs)
            }
            .scrollIndicators(.hidden)
            .gitHubSurface()
        }
    }

    private func tagRow(_ tag: GitHubStarTag) -> some View {
        let usage = store.tagUsageCount(tag.id)
        let index = allTags.firstIndex { $0.id == tag.id } ?? 0
        return GitHubTagRow(
            tag: tag,
            usage: usage,
            canMoveUp: !sortByUsage && index > 0,
            canMoveDown: !sortByUsage && index < allTags.count - 1,
            onMoveUp: { move(tag, to: index - 1) },
            onMoveDown: { move(tag, to: index + 1) },
            onManage: { assignContext = AssignContext(tagID: tag.id) },
            onEdit: { editorContext = EditorContext(tag: tag) },
            onRemoveAll: { confirm = .removeFromAll(tag) },
            onDelete: { confirm = .delete(tag) }
        )
    }

    private func move(_ tag: GitHubStarTag, to index: Int) {
        do {
            try store.moveTag(id: tag.id, to: index)
        } catch {
            showError(L10n.GitHubStars.errorMessage(error))
        }
    }

    private func alert(_ item: Confirm) -> Alert {
        switch item {
        case .delete(let tag):
            let usage = store.tagUsageCount(tag.id)
            return Alert(
                title: Text(L10n.GitHubStars.tagsDeleteConfirm(tag.name)),
                message: Text(L10n.GitHubStars.tagsDeleteConfirmMessage(usage)),
                primaryButton: .destructive(Text(L10n.GitHubStars.deleteTag)) {
                    do {
                        try store.deleteTag(id: tag.id)
                        showNotice(L10n.GitHubStars.tagsSaved)
                    } catch {
                        showError(L10n.GitHubStars.errorMessage(error))
                    }
                },
                secondaryButton: .cancel(Text(L10n.Common.cancel))
            )
        case .removeFromAll(let tag):
            let ids = Set(store.userData.metadata.filter { $0.tagIDs.contains(tag.id) }.map(\.repoID))
            return Alert(
                title: Text(L10n.GitHubStars.tagsRemoveFromAllTitle(tag.name)),
                message: Text(L10n.GitHubStars.tagsRemoveFromAllMessage(ids.count)),
                primaryButton: .destructive(Text(L10n.GitHubStars.tagsRemoveFromAll)) {
                    do {
                        try store.removeTagFromRepos(tagID: tag.id, repoIDs: ids)
                        showNotice(L10n.GitHubStars.tagsSaved)
                    } catch {
                        showError(L10n.GitHubStars.errorMessage(error))
                    }
                },
                secondaryButton: .cancel(Text(L10n.Common.cancel))
            )
        }
    }
}

// MARK: - 标签行

private struct GitHubTagRow: View {
    let tag: GitHubStarTag
    let usage: Int
    let canMoveUp: Bool
    let canMoveDown: Bool
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onManage: () -> Void
    let onEdit: () -> Void
    let onRemoveAll: () -> Void
    let onDelete: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    var body: some View {
        HStack(spacing: Layout.Spacing.s) {
            HStack(spacing: Layout.Spacing.s) {
                iconWell
                Text(tag.name)
                    .font(Type.body.weight(.medium))
                    .foregroundStyle(Theme.rowText)
                    .lineLimit(1)
                Text(L10n.GitHubStars.tagsUsage(usage))
                    .font(Type.meta)
                    .foregroundStyle(Theme.textBody)
                    .monospacedDigit()
            }
            Spacer(minLength: Layout.Spacing.s)
            if canMoveUp || canMoveDown {
                GitHubIconButton(symbol: "chevron.up", label: L10n.GitHubStars.tagsMoveUp,
                                 enabled: canMoveUp, size: 26, action: onMoveUp)
                GitHubIconButton(symbol: "chevron.down", label: L10n.GitHubStars.tagsMoveDown,
                                 enabled: canMoveDown, size: 26, action: onMoveDown)
            }
            PanelTextButton(title: L10n.GitHubStars.tagsManageRepos) { onManage() }
            PanelTextButton(title: L10n.GitHubStars.tagsEdit) { onEdit() }
            Menu {
                Button(L10n.GitHubStars.tagsRemoveFromAll) { onRemoveAll() }
                    .disabled(usage == 0)
                Button(L10n.GitHubStars.deleteTag, role: .destructive) { onDelete() }
            } label: {
                Image(systemName: "ellipsis")
                    .font(Type.label)
                    .foregroundStyle(Theme.textBody)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(L10n.GitHubStars.more)
        }
        .padding(.horizontal, Layout.Spacing.s)
        .frame(height: 44)
        .background(hovering ? Theme.controlHoverFill : Color.clear,
                    in: RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius, style: .continuous))
        .onHover { hovering = $0 }
        .animation(GitHubMotion.animation(Layout.Motion.hoverFeedback), value: hovering)
    }

    private var iconWell: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Theme.chipFill)
            if let symbol = GitHubTagAppearance.symbolName(for: tag.symbol) {
                Image(systemName: symbol)
                    .font(Type.meta.weight(.semibold))
                    .foregroundStyle(GitHubTagAppearance.color(for: tag.color) ?? Theme.textBody)
            } else if let color = GitHubTagAppearance.color(for: tag.color) {
                Circle()
                    .fill(color)
                    .frame(width: 9, height: 9)
            } else {
                Image(systemName: "tag")
                    .font(Type.meta)
                    .foregroundStyle(Theme.textBody)
            }
        }
        .frame(width: 26, height: 26)
    }
}

// MARK: - 新建 / 编辑标签

private struct GitHubTagEditorSheet: View {
    let store: GitHubStarsStore
    let tag: GitHubStarTag?
    let showNotice: (String) -> Void
    let showError: (String) -> Void
    let onClose: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var name: String
    @State private var colorID: String
    @State private var symbolID: String

    init(store: GitHubStarsStore, tag: GitHubStarTag?,
         showNotice: @escaping (String) -> Void,
         showError: @escaping (String) -> Void,
         onClose: @escaping () -> Void) {
        self.store = store
        self.tag = tag
        self.showNotice = showNotice
        self.showError = showError
        self.onClose = onClose
        _name = State(initialValue: tag?.name ?? "")
        _colorID = State(initialValue: tag?.color ?? "")
        _symbolID = State(initialValue: tag?.symbol ?? "")
    }

    private var selectedColorTitle: String {
        GitHubTagAppearance.colorOptions.first { $0.id == colorID }?.title
            ?? L10n.GitHubStars.tagsColorDefault
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.Spacing.l) {
            Text(tag == nil ? L10n.GitHubStars.tagsNew : L10n.GitHubStars.tagsEdit)
                .font(Type.panel.weight(.semibold))
                .foregroundStyle(Theme.rowText)

            fieldBlock(L10n.GitHubStars.tagsName) {
                TextField("", text: $name,
                          prompt: Text(L10n.GitHubStars.tagsName).foregroundStyle(Theme.searchHint))
                    .textFieldStyle(.plain)
                    .font(Type.body)
                    .padding(.horizontal, Layout.Spacing.s + 1)
                    .frame(height: 30)
                    .background(Theme.editWell(for: scheme),
                                in: RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius,
                                                     style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius, style: .continuous)
                            .strokeBorder(Theme.hairline.opacity(0.7), lineWidth: 0.5)
                    }
            }

            fieldBlock(L10n.GitHubStars.tagsColor) {
                VStack(alignment: .leading, spacing: Layout.Spacing.s) {
                    HStack(spacing: Layout.Spacing.xs) {
                        ForEach(GitHubTagAppearance.colorOptions) { option in
                            colorSwatch(option)
                        }
                    }
                    Text(selectedColorTitle)
                        .font(Type.meta)
                        .foregroundStyle(Theme.textBody)
                }
            }

            fieldBlock(L10n.GitHubStars.tagsIcon) {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(32), spacing: 6), count: 8),
                          alignment: .leading, spacing: 6) {
                    symbolButton(id: "", symbol: "minus", title: L10n.GitHubStars.tagsIconNone)
                    ForEach(GitHubTagAppearance.symbolOptions) { option in
                        symbolButton(id: option.id, symbol: option.symbol, title: option.title)
                    }
                }
            }

            HStack(spacing: Layout.Spacing.s) {
                Spacer(minLength: 0)
                PanelTextButton(title: L10n.Common.cancel) { onClose() }
                GitHubPrimaryButton(title: L10n.Common.save,
                                    enabled: !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                    save()
                }
            }
        }
        .padding(Layout.Spacing.xl)
        .frame(width: 420)
    }

    private func fieldBlock<Content: View>(_ title: String,
                                           @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Layout.Spacing.xs + 2) {
            Text(title)
                .font(Type.meta.weight(.semibold))
                .foregroundStyle(Theme.textBody)
            content()
        }
    }

    private func colorSwatch(_ option: GitHubTagAppearance.ColorOption) -> some View {
        let selected = colorID == option.id
        return Button {
            colorID = option.id
        } label: {
            ZStack {
                Circle()
                    .fill(Theme.chipFill)
                if let color = option.color {
                    Circle()
                        .fill(color)
                        .frame(width: 18, height: 18)
                } else {
                    Image(systemName: "circle.dashed")
                        .font(Type.meta)
                        .foregroundStyle(Theme.textBody)
                }
            }
            .frame(width: 30, height: 30)
            .overlay {
                if selected {
                    Circle()
                        .strokeBorder(Theme.ink, lineWidth: 1.5)
                }
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(option.title)
        .accessibilityLabel(option.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func symbolButton(id: String, symbol: String, title: String) -> some View {
        let selected = symbolID == id
        return Button {
            symbolID = id
        } label: {
            Image(systemName: symbol)
                .font(Type.label.weight(.medium))
                .foregroundStyle(selected ? Theme.inkInverted : Theme.textBody)
                .frame(width: 32, height: 30)
                .background(selected ? Theme.ink : Theme.chipFill,
                            in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            if let tag {
                if trimmed != tag.name { try store.renameTag(id: tag.id, to: trimmed) }
                try store.setTagAppearance(id: tag.id,
                                           color: colorID.isEmpty ? nil : colorID,
                                           symbol: symbolID.isEmpty ? nil : symbolID)
            } else {
                _ = try store.addTag(named: trimmed,
                                     color: colorID.isEmpty ? nil : colorID,
                                     symbol: symbolID.isEmpty ? nil : symbolID)
            }
            showNotice(L10n.GitHubStars.tagsSaved)
            onClose()
        } catch {
            showError(L10n.GitHubStars.errorMessage(error))
        }
    }
}

// MARK: - 标签分配仓库

private struct GitHubTagAssignSheet: View {
    let store: GitHubStarsStore
    let tagID: UUID
    let showNotice: (String) -> Void
    let showError: (String) -> Void
    let onClose: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var searchText = ""
    @State private var selected: Set<Int64> = []
    @State private var initialized = false

    private var tag: GitHubStarTag? {
        store.userData.tags.first { $0.id == tagID }
    }

    private var filteredStars: [GitHubStar] {
        let needle = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return store.stars }
        return store.stars.filter { star in
            let meta = store.metadata(for: star.id)
            return "\(star.fullName) \(meta.alias) \(star.summary ?? "")".lowercased().contains(needle)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.Spacing.m) {
            VStack(alignment: .leading, spacing: Layout.Spacing.xs) {
                Text(L10n.GitHubStars.tagsAssignTitle(tag?.name ?? ""))
                    .font(Type.panel.weight(.semibold))
                    .foregroundStyle(Theme.rowText)
                Text(L10n.GitHubStars.tagsAssignHint)
                    .font(Type.meta)
                    .foregroundStyle(Theme.textBody)
            }
            HStack(spacing: Layout.Spacing.s) {
                GitHubSearchField(placeholder: L10n.GitHubStars.searchPlaceholder, text: $searchText)
                    .frame(maxWidth: .infinity)
                PanelTextButton(title: L10n.GitHubStars.batchSelectAll) {
                    selected = Set(store.stars.map(\.id))
                }
                PanelTextButton(title: L10n.GitHubStars.batchClearSelection) {
                    selected.removeAll()
                }
            }
            if store.stars.isEmpty {
                GitHubEmptyState(symbol: "star", title: L10n.GitHubStars.emptyNoStars)
                    .gitHubSurface()
            } else if filteredStars.isEmpty {
                GitHubEmptyState(symbol: "magnifyingglass",
                                 title: L10n.GitHubStars.emptyFilteredTitle)
                    .gitHubSurface()
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(filteredStars) { star in
                            GitHubAssignRow(star: star,
                                            checked: selected.contains(star.id),
                                            alias: store.metadata(for: star.id).alias) {
                                if selected.contains(star.id) {
                                    selected.remove(star.id)
                                } else {
                                    selected.insert(star.id)
                                }
                            }
                        }
                    }
                    .padding(Layout.Spacing.xs)
                }
                .scrollIndicators(.hidden)
                .gitHubSurface()
            }
            HStack(spacing: Layout.Spacing.s) {
                Text(L10n.GitHubStars.batchSelected(selected.count))
                    .font(Type.meta)
                    .foregroundStyle(Theme.textBody)
                    .monospacedDigit()
                Spacer(minLength: 0)
                PanelTextButton(title: L10n.Common.cancel) { onClose() }
                GitHubPrimaryButton(title: L10n.GitHubStars.tagsApply) { apply() }
            }
        }
        .padding(Layout.Spacing.xl)
        .frame(width: 500, height: 500, alignment: .topLeading)
        .onAppear {
            guard !initialized else { return }
            initialized = true
            selected = Set(store.userData.metadata.filter { $0.tagIDs.contains(tagID) }.map(\.repoID))
        }
    }

    private func apply() {
        let allIDs = Set(store.stars.map(\.id))
        let currentlyAssigned = Set(store.userData.metadata
            .filter { $0.tagIDs.contains(tagID) }
            .map(\.repoID))
        let toAdd = selected.intersection(allIDs).subtracting(currentlyAssigned)
        let toRemove = currentlyAssigned.intersection(allIDs).subtracting(selected)
        do {
            if !toRemove.isEmpty { try store.removeTagFromRepos(tagID: tagID, repoIDs: toRemove) }
            if !toAdd.isEmpty { try store.addTagToRepos(tagID: tagID, repoIDs: toAdd) }
            showNotice(L10n.GitHubStars.tagsSaved)
            onClose()
        } catch {
            showError(L10n.GitHubStars.errorMessage(error))
        }
    }
}

private struct GitHubAssignRow: View {
    let star: GitHubStar
    let checked: Bool
    let alias: String
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Layout.Spacing.s) {
                Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                    .font(Type.body)
                    .foregroundStyle(checked ? Theme.ink : Theme.textBody)
                VStack(alignment: .leading, spacing: 1) {
                    Text(alias.isEmpty ? star.fullName : "\(alias) · \(star.fullName)")
                        .font(Type.label.weight(.medium))
                        .foregroundStyle(Theme.rowText)
                        .lineLimit(1)
                    if let summary = star.summary, !summary.isEmpty {
                        Text(summary)
                            .font(Type.meta)
                            .foregroundStyle(Theme.textBody)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Layout.Spacing.s)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(checked ? Theme.multiSelectionFill
                        : (hovering ? Theme.controlHoverFill : Color.clear),
                        in: RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(GitHubMotion.animation(Layout.Motion.hoverFeedback), value: hovering)
    }
}
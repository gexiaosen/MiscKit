import AppKit
import MiscKitCore
import SwiftUI

/// GitHub 星标仓库工作区：左侧仓库列表 + 右侧本地标签/别名/笔记。
/// 只有用户点同步或连接时才会访问 api.github.com。
struct GitHubStarsPane: View {
    static let contentHeight: CGFloat = 520

    private enum Gauge {
        static let listWidth: CGFloat = 270
        static let bodyHeight: CGFloat = 394
        static let headerHeight: CGFloat = 24
        static let filterHeight: CGFloat = 30
        static let footerHeight: CGFloat = 24
        static let noteHeight: CGFloat = 76
    }

    private enum ConfirmAction: Identifiable {
        case disconnect
        case clearCache
        case clearUserData
        case deleteTag(GitHubStarTag)

        var id: String {
            switch self {
            case .disconnect: return "disconnect"
            case .clearCache: return "clearCache"
            case .clearUserData: return "clearUserData"
            case .deleteTag(let tag): return "deleteTag-\(tag.id.uuidString)"
            }
        }
    }

    @Environment(\.appLanguage) private var appLanguage
    @Environment(\.colorScheme) private var scheme
    @State private var store = GitHubStarsStore.shared

    @State private var searchText = ""
    @State private var filter: GitHubStarsFilter = .all
    @State private var selectedTagID: UUID?
    @State private var sort: GitHubStarsSortOrder = .starredAt
    @State private var selectedRepoID: Int64?

    @State private var tokenDraft = ""
    @State private var aliasDraft = ""
    @State private var noteDraft = ""
    @State private var newTagName = ""
    @State private var renameTagText = ""

    @State private var notice: String?
    @State private var actionError: String?
    @State private var confirmAction: ConfirmAction?
    @State private var tagToRename: GitHubStarTag?
    @State private var showRenameAlert = false

    @State private var saveTask: Task<Void, Never>?
    @State private var noticeTask: Task<Void, Never>?
    @State private var didLoad = false

    @FocusState private var searchFocused: Bool
    @FocusState private var tokenFocused: Bool

    var body: some View {
        let _ = appLanguage
        Group {
            if store.hasToken {
                connectedBody
            } else {
                connectBody
            }
        }
        .padding(.horizontal, Layout.Metric.barTextInset)
        .padding(.vertical, Layout.Spacing.m)
        .frame(height: Self.contentHeight, alignment: .top)
        .onAppear(perform: loadInitialState)
        .onDisappear(perform: tearDown)
        .onChange(of: store.hasToken) { _, connected in
            if connected {
                reconcileSelection()
                searchFocused = true
            } else {
                tokenDraft = ""
                tokenFocused = true
            }
        }
        .onChange(of: store.stars) { _, _ in reconcileSelection() }
        .onChange(of: searchText) { _, _ in reconcileSelection() }
        .onChange(of: filter) { _, _ in reconcileSelection() }
        .onChange(of: selectedTagID) { _, _ in reconcileSelection() }
        .onChange(of: newTagName) { _, _ in
            if actionError != nil { actionError = nil }
        }
        .alert(item: $confirmAction) { action in
            confirmAlert(action)
        }
    }

    // MARK: - 初始与状态

    private var visibleStars: [GitHubStar] {
        store.filteredStars(search: searchText, filter: filter, tagID: selectedTagID, sort: sort)
    }

    private var selectedStar: GitHubStar? {
        guard let selectedRepoID else { return nil }
        return store.stars.first { $0.id == selectedRepoID }
    }

    private func loadInitialState() {
        guard !didLoad else { return }
        didLoad = true
        if store.hasToken {
            reconcileSelection()
            searchFocused = true
        } else {
            tokenFocused = true
        }
    }

    private func tearDown() {
        _ = commitDraftsNow()
        saveTask?.cancel()
        noticeTask?.cancel()
    }

    private func reconcileSelection() {
        guard store.hasToken else { return }
        let visible = visibleStars
        if let selectedRepoID, visible.contains(where: { $0.id == selectedRepoID }) {
            return
        }
        if let first = visible.first {
            _ = select(id: first.id)
        } else {
            saveTask?.cancel()
            saveTask = nil
            selectedRepoID = nil
            aliasDraft = ""
            noteDraft = ""
        }
    }

    @discardableResult
    private func select(id: Int64) -> Bool {
        if id == selectedRepoID { return true }
        guard commitDraftsNow() else { return false }
        saveTask?.cancel()
        saveTask = nil
        selectedRepoID = id
        let meta = store.metadata(for: id)
        aliasDraft = meta.alias
        noteDraft = meta.note
        actionError = nil
        return true
    }

    private func scheduleSave() {
        saveTask?.cancel()
        guard selectedRepoID != nil else { return }
        saveTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            _ = commitDraftsNow()
        }
    }

    @discardableResult
    private func commitDraftsNow() -> Bool {
        saveTask?.cancel()
        saveTask = nil
        guard let id = selectedRepoID else { return true }
        let alias = aliasDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let note = noteDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let meta = store.metadata(for: id)
        if alias == meta.alias && note == meta.note { return true }
        do {
            try store.updateMetadata(repoID: id, alias: alias, note: note)
            actionError = nil
            return true
        } catch {
            actionError = L10n.GitHubStars.errorMessage(error)
            return false
        }
    }

    private func showNotice(_ text: String) {
        noticeTask?.cancel()
        notice = text
        noticeTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            notice = nil
        }
    }

    private func formatDate(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted)
            .locale(appLanguage.resolved.locale))
    }

    // MARK: - 未连接

    private var canConnect: Bool {
        !store.isConnecting && !store.isSyncing
            && !tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var connectBody: some View {
        VStack(spacing: Layout.Spacing.m) {
            Spacer(minLength: 0)
            VStack(spacing: Layout.Spacing.m) {
                Image(systemName: "star")
                    .font(Type.display)
                    .foregroundStyle(Theme.ink)
                    .accessibilityHidden(true)
                Text(L10n.GitHubStars.connectTitle)
                    .font(Type.panel.weight(.semibold))
                    .foregroundStyle(Theme.rowText)
                Text(L10n.GitHubStars.connectDetail)
                    .font(Type.label)
                    .foregroundStyle(Theme.textBody)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 500)
                HStack(spacing: Layout.Spacing.s) {
                    SecureField(L10n.GitHubStars.tokenPlaceholder, text: $tokenDraft)
                        .textFieldStyle(.plain)
                        .font(Type.label)
                        .focused($tokenFocused)
                        .onSubmit { submitConnect() }
                        .padding(.horizontal, Layout.Spacing.m)
                        .frame(width: 300, height: 32)
                        .background(Theme.editWell(for: scheme),
                                    in: RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius,
                                                         style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius, style: .continuous)
                                .strokeBorder(Theme.hairline, lineWidth: 0.5)
                        }
                    GitHubPrimaryButton(title: store.isConnecting ? L10n.GitHubStars.connecting
                                          : L10n.GitHubStars.connectAction,
                                        enabled: canConnect) {
                        submitConnect()
                    }
                }
                Text(L10n.GitHubStars.tokenHelp)
                    .font(Type.meta)
                    .foregroundStyle(Theme.textBody)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 500)
                Button(action: openTokenPage) {
                    Text(L10n.GitHubStars.tokenPage)
                        .font(Type.label.weight(.medium))
                        .foregroundStyle(Theme.ink)
                        .underline(true, color: Theme.ink.opacity(0.35))
                }
                .buttonStyle(.plain)
                if let error = store.syncError {
                    Text(L10n.GitHubStars.error(error))
                        .font(Type.meta.weight(.medium))
                        .foregroundStyle(error == .cancelled ? Theme.textBody : Theme.errorText)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 500)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 已连接整体

    private var connectedBody: some View {
        VStack(spacing: Layout.Spacing.s) {
            header
                .frame(height: Gauge.headerHeight)
            filterBar
                .frame(height: Gauge.filterHeight)
            if store.stars.isEmpty {
                connectedEmpty
                    .frame(height: Gauge.bodyHeight)
            } else {
                splitBody
                    .frame(height: Gauge.bodyHeight)
            }
            footer
                .frame(height: Gauge.footerHeight)
        }
    }

    private var header: some View {
        HStack(spacing: Layout.Spacing.s) {
            if store.isSyncing {
                ProgressView()
                    .controlSize(.mini)
                Text(L10n.GitHubStars.syncing(store.syncProgress))
                    .font(Type.meta.weight(.medium))
                    .foregroundStyle(Theme.textBody)
                    .monospacedDigit()
                    .lineLimit(1)
            } else if let login = store.accountLogin, !login.isEmpty {
                Text(L10n.GitHubStars.connected(login))
                    .font(Type.meta.weight(.medium))
                    .foregroundStyle(Theme.textBody)
                    .lineLimit(1)
            } else {
                Text(L10n.GitHubStars.neverSynced)
                    .font(Type.meta.weight(.medium))
                    .foregroundStyle(Theme.textBody)
                    .lineLimit(1)
            }
            if !store.isSyncing, let syncedAt = store.lastSyncedAt {
                Text("·")
                    .font(Type.meta)
                    .foregroundStyle(Theme.textBody)
                Text(L10n.GitHubStars.lastSync(formatDate(syncedAt)))
                    .font(Type.meta)
                    .foregroundStyle(Theme.textBody)
                    .lineLimit(1)
            }
            Spacer(minLength: Layout.Spacing.s)
            if store.isSyncing {
                PanelTextButton(title: L10n.GitHubStars.cancel) { cancelSync() }
            } else {
                PanelTextButton(title: L10n.GitHubStars.sync) { startSync() }
            }
            Menu {
                moreMenuContent
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(Type.label)
                    .foregroundStyle(Theme.textBody)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(L10n.GitHubStars.more)
        }
    }

    @ViewBuilder
    private var moreMenuContent: some View {
        Button(L10n.GitHubStars.menuClearCache) {
            confirmAction = .clearCache
        }
        .disabled(store.isSyncing)
        Button(L10n.GitHubStars.menuClearUserData) {
            confirmAction = .clearUserData
        }
        Divider()
        Button(L10n.GitHubStars.menuDisconnect) {
            confirmAction = .disconnect
        }
    }

    private var filterBar: some View {
        HStack(spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(Type.meta)
                    .foregroundStyle(Theme.decorationOnly)
                TextField(L10n.GitHubStars.searchPlaceholder, text: $searchText)
                    .textFieldStyle(.plain)
                    .font(Type.label)
                    .focused($searchFocused)
            }
            .padding(.horizontal, Layout.Spacing.s)
            .frame(height: 26)
            .background(Theme.chipFill, in: Capsule())
            .frame(maxWidth: .infinity)

            Menu {
                ForEach(GitHubStarsFilter.allCases, id: \.self) { option in
                    Toggle(filterTitle(option), isOn: Binding(
                        get: { filter == option },
                        set: { on in if on { filter = option } }
                    ))
                }
            } label: {
                filterPill(filterTitle(filter))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(L10n.GitHubStars.filterAll)

            Menu {
                Toggle(L10n.GitHubStars.allTags, isOn: Binding(
                    get: { selectedTagID == nil },
                    set: { on in if on { selectedTagID = nil } }
                ))
                if !store.userData.tags.isEmpty {
                    Divider()
                    ForEach(store.userData.tags) { tag in
                        Toggle(tag.name, isOn: Binding(
                            get: { selectedTagID == tag.id },
                            set: { on in if on { selectedTagID = tag.id } }
                        ))
                    }
                }
            } label: {
                filterPill(tagMenuTitle)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(L10n.GitHubStars.allTags)

            Menu {
                ForEach(GitHubStarsSortOrder.allCases, id: \.self) { option in
                    Toggle(sortTitle(option), isOn: Binding(
                        get: { sort == option },
                        set: { on in if on { sort = option } }
                    ))
                }
            } label: {
                filterPill(sortTitle(sort))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(L10n.GitHubStars.sortLabel)
        }
    }

    private func filterTitle(_ option: GitHubStarsFilter) -> String {
        switch option {
        case .all: return L10n.GitHubStars.filterAll
        case .untagged: return L10n.GitHubStars.filterUntagged
        case .noted: return L10n.GitHubStars.filterNoted
        }
    }

    private func sortTitle(_ option: GitHubStarsSortOrder) -> String {
        switch option {
        case .starredAt: return L10n.GitHubStars.sortStarred
        case .stars: return L10n.GitHubStars.sortStars
        case .pushed: return L10n.GitHubStars.sortPushed
        case .name: return L10n.GitHubStars.sortName
        }
    }

    private var tagMenuTitle: String {
        if let tagID = selectedTagID,
           let tag = store.userData.tags.first(where: { $0.id == tagID }) {
            return L10n.GitHubStars.tagFilter(tag.name)
        }
        return L10n.GitHubStars.allTags
    }

    private func filterPill(_ title: String) -> some View {
        HStack(spacing: 3) {
            Text(title)
                .font(Type.label)
                .foregroundStyle(Theme.textBody)
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(Type.micro.weight(.semibold))
                .foregroundStyle(Theme.textBody)
        }
        .padding(.horizontal, 9)
        .frame(height: 26)
        .background(Theme.chipFill, in: Capsule())
        .contentShape(Capsule())
    }

    private var connectedEmpty: some View {
        VStack(spacing: Layout.Spacing.s) {
            Image(systemName: "star")
                .font(Type.row)
                .foregroundStyle(Theme.decorationOnly)
                .accessibilityHidden(true)
            Text(L10n.GitHubStars.emptyNoStars)
                .font(Type.row.weight(.semibold))
                .foregroundStyle(Theme.rowText)
            Text(L10n.GitHubStars.emptyNoStarsHint)
                .font(Type.label)
                .foregroundStyle(Theme.textBody)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 360)
            if let error = store.syncError {
                Text(L10n.GitHubStars.error(error))
                    .font(Type.meta.weight(.medium))
                    .foregroundStyle(error == .cancelled ? Theme.textBody : Theme.errorText)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 420)
            }
            if store.isSyncing {
                Text(L10n.GitHubStars.syncing(store.syncProgress))
                    .font(Type.label)
                    .foregroundStyle(Theme.textBody)
                    .monospacedDigit()
            } else {
                GitHubPrimaryButton(title: L10n.GitHubStars.sync, enabled: true) {
                    startSync()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.contentWell(for: scheme),
                    in: RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 0.5)
        }
    }

    private var splitBody: some View {
        HStack(alignment: .top, spacing: Layout.Spacing.m) {
            listColumn
                .frame(width: Gauge.listWidth, height: Gauge.bodyHeight)
            detailColumn
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: Gauge.bodyHeight)
    }

    // MARK: - 左侧列表

    private var listColumn: some View {
        Group {
            if visibleStars.isEmpty {
                VStack(alignment: .leading, spacing: Layout.Spacing.xs) {
                    Text(L10n.GitHubStars.emptyNoMatch)
                        .font(Type.label.weight(.medium))
                        .foregroundStyle(Theme.textBody)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(Layout.Spacing.m)
                .background(Theme.contentWell(for: scheme),
                            in: RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius, style: .continuous)
                        .strokeBorder(Theme.hairline, lineWidth: 0.5)
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: Layout.Metric.rowSpacing) {
                        ForEach(visibleStars) { star in
                            GitHubStarRow(star: star,
                                          metadata: store.metadata(for: star.id),
                                          tagNames: store.tags(for: star.id).map(\.name),
                                          isSelected: star.id == selectedRepoID,
                                          locale: appLanguage.resolved.locale) {
                                _ = select(id: star.id)
                            }
                        }
                    }
                    .padding(Layout.Spacing.xs)
                }
                .scrollIndicators(.hidden)
                .background(Theme.contentWell(for: scheme),
                            in: RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius, style: .continuous)
                        .strokeBorder(Theme.hairline, lineWidth: 0.5)
                }
            }
        }
    }

    // MARK: - 右侧详情

    private var detailColumn: some View {
        Group {
            if let star = selectedStar {
                detailCard(star)
            } else {
                VStack {
                    Text(L10n.GitHubStars.emptySelect)
                        .font(Type.label)
                        .foregroundStyle(Theme.textBody)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.contentWell(for: scheme),
                            in: RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius, style: .continuous)
                        .strokeBorder(Theme.hairline, lineWidth: 0.5)
                }
            }
        }
    }

    private func detailCard(_ star: GitHubStar) -> some View {
        let meta = store.metadata(for: star.id)
        let assigned = Set(meta.tagIDs)
        return VStack(alignment: .leading, spacing: 6) {
            detailTitle(star: star, meta: meta)
            if !meta.alias.isEmpty {
                Text(star.fullName)
                    .font(Type.meta)
                    .foregroundStyle(Theme.textBody)
                    .lineLimit(1)
            }
            if let summary = star.summary {
                Text(summary)
                    .font(Type.label)
                    .foregroundStyle(Theme.textBody)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            detailMeta(star)
            Rectangle()
                .fill(Theme.hairline)
                .frame(height: 0.5)
            TextField(L10n.GitHubStars.aliasPlaceholder, text: aliasBinding)
                .textFieldStyle(.plain)
                .font(Type.label)
                .padding(.horizontal, Layout.Spacing.s)
                .frame(height: 28)
                .background(Theme.editWell(for: scheme),
                            in: RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius,
                                                 style: .continuous))
            tagsSection(star: star, assigned: assigned)
            noteEditor
            Spacer(minLength: 0)
            actionsRow(star)
        }
        .padding(Layout.Spacing.m)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.contentWell(for: scheme),
                    in: RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 0.5)
        }
        .alert(L10n.GitHubStars.tagRenameTitle, isPresented: $showRenameAlert) {
            TextField(L10n.GitHubStars.tagRenamePlaceholder, text: $renameTagText)
            Button(L10n.Common.save) { commitRenameTag() }
            Button(L10n.Common.cancel, role: .cancel) { tagToRename = nil }
        }
    }

    private func detailTitle(star: GitHubStar, meta: GitHubStarMetadata) -> some View {
        HStack(spacing: 6) {
            Text(meta.alias.isEmpty ? star.fullName : meta.alias)
                .font(Type.row.weight(.semibold))
                .foregroundStyle(Theme.rowText)
                .lineLimit(1)
                .textSelection(.enabled)
            if star.archived {
                Text(L10n.GitHubStars.archived)
                    .font(Type.micro.weight(.medium))
                    .foregroundStyle(Theme.warningText)
                    .padding(.horizontal, 6)
                    .frame(height: 18)
                    .background(Theme.warningFill, in: Capsule())
            }
            Spacer(minLength: 0)
        }
        .frame(height: 22)
    }

    private func detailMeta(_ star: GitHubStar) -> some View {
        var parts: [String] = []
        if let language = star.language, !language.isEmpty { parts.append(language) }
        parts.append("★ \(compactCount(star.stargazersCount))")
        if let license = star.license, !license.isEmpty { parts.append(license) }
        var dates: [String] = []
        if let starredAt = star.starredAt {
            dates.append(L10n.GitHubStars.starredOn(formatDate(starredAt)))
        }
        if let pushedAt = star.pushedAt {
            dates.append(L10n.GitHubStars.pushedOn(formatDate(pushedAt)))
        }
        return VStack(alignment: .leading, spacing: 2) {
            Text(parts.joined(separator: " · "))
                .font(Type.meta)
                .foregroundStyle(Theme.textBody)
                .lineLimit(1)
            if !dates.isEmpty {
                Text(dates.joined(separator: " · "))
                    .font(Type.meta)
                    .foregroundStyle(Theme.textBody)
                    .lineLimit(1)
            }
        }
    }

    private func tagsSection(star: GitHubStar, assigned: Set<UUID>) -> some View {
        VStack(alignment: .leading, spacing: Layout.Spacing.xs) {
            HStack(spacing: 6) {
                Text(L10n.GitHubStars.tagsTitle)
                    .font(Type.meta.weight(.medium))
                    .foregroundStyle(Theme.secondaryText)
                if store.userData.tags.isEmpty {
                    Text(L10n.GitHubStars.noTags)
                        .font(Type.meta)
                        .foregroundStyle(Theme.textBody)
                }
                Spacer(minLength: 0)
            }
            .frame(height: 16)

            if !store.userData.tags.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: Layout.Spacing.xs) {
                        ForEach(store.userData.tags) { tag in
                            GitHubTagChip(title: tag.name, isOn: assigned.contains(tag.id),
                                          action: { toggleTag(tag, star: star) },
                                          onRename: { beginRename(tag) },
                                          onDelete: { confirmAction = .deleteTag(tag) })
                        }
                    }
                    .padding(.vertical, 1)
                }
                .scrollIndicators(.hidden)
                .frame(height: 24)
            }

            HStack(spacing: Layout.Spacing.xs) {
                TextField(L10n.GitHubStars.newTagPlaceholder, text: $newTagName)
                    .textFieldStyle(.plain)
                    .font(Type.label)
                    .onSubmit { addTag(to: star) }
                    .padding(.horizontal, Layout.Spacing.s)
                    .frame(height: 24)
                    .background(Theme.editWell(for: scheme),
                                in: RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius,
                                                     style: .continuous))
                PanelTextButton(title: L10n.GitHubStars.addTag,
                                enabled: !newTagName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                    addTag(to: star)
                }
            }
        }
    }

    private var noteEditor: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius, style: .continuous)
                .fill(Theme.editWell(for: scheme))
            TextEditor(text: noteBinding)
                .font(Type.body)
                .foregroundStyle(Theme.rowText)
                .scrollContentBackground(.hidden)
                .padding(4)
            if noteDraft.isEmpty {
                Text(L10n.GitHubStars.notePlaceholder)
                    .font(Type.body)
                    .foregroundStyle(Theme.searchHint)
                    .padding(.horizontal, Layout.Spacing.m + 1)
                    .padding(.vertical, Layout.Spacing.s + 1)
                    .allowsHitTesting(false)
            }
        }
        .frame(height: Gauge.noteHeight)
        .overlay {
            RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 0.5)
        }
    }

    private func actionsRow(_ star: GitHubStar) -> some View {
        HStack(spacing: 2) {
            PanelTextButton(title: L10n.GitHubStars.openRepo) {
                openExternal(star.htmlURL)
            }
            PanelTextButton(title: L10n.GitHubStars.openReleases) {
                openExternal(star.releasesURL)
            }
            PanelTextButton(title: L10n.GitHubStars.copyCloneURL) {
                copyCloneURL(star)
            }
            Spacer(minLength: 0)
        }
        .frame(height: 24)
    }

    private var aliasBinding: Binding<String> {
        Binding(get: { aliasDraft }, set: { value in
            aliasDraft = value
            scheduleSave()
        })
    }

    private var noteBinding: Binding<String> {
        Binding(get: { noteDraft }, set: { value in
            noteDraft = value
            scheduleSave()
        })
    }

    // MARK: - 底栏

    @ViewBuilder
    private var footer: some View {
        HStack(spacing: Layout.Spacing.s) {
            if let actionError {
                footerText(actionError, color: Theme.errorText)
            } else if let error = store.syncError {
                footerText(L10n.GitHubStars.error(error),
                           color: error == .cancelled ? Theme.textBody : Theme.errorText)
            } else if let notice {
                footerText(notice, color: Theme.successText)
            } else if let star = selectedStar, !store.metadata(for: star.id).isEmpty,
                      draftsMatchSaved(star) {
                footerText(L10n.GitHubStars.saved, color: Theme.textBody)
            }
            Spacer(minLength: 0)
        }
        .frame(height: Gauge.footerHeight)
    }

    private func footerText(_ text: String, color: Color) -> some View {
        Text(text)
            .font(Type.meta.weight(.medium))
            .foregroundStyle(color)
            .lineLimit(1)
            .help(text)
    }

    private func draftsMatchSaved(_ star: GitHubStar) -> Bool {
        let meta = store.metadata(for: star.id)
        return aliasDraft.trimmingCharacters(in: .whitespacesAndNewlines) == meta.alias
            && noteDraft.trimmingCharacters(in: .whitespacesAndNewlines) == meta.note
    }

    // MARK: - 动作

    private func startSync() {
        actionError = nil
        notice = nil
        store.startSync()
    }

    private func cancelSync() {
        store.cancelSync()
    }

    private func submitConnect() {
        guard canConnect else { return }
        actionError = nil
        store.startConnect(with: tokenDraft)
    }

    private func openTokenPage() {
        openExternal("https://github.com/settings/tokens")
    }

    private func openExternal(_ raw: String) {
        guard let url = URL(string: raw), url.scheme == "https", url.host == "github.com" else {
            actionError = L10n.Actions.invalidURL(raw)
            return
        }
        actionError = nil
        NSWorkspace.shared.open(url)
    }

    private func copyCloneURL(_ star: GitHubStar) {
        guard ClipboardGuard.shared.write(star.cloneURL) else {
            actionError = L10n.Actions.clipboardFailed
            return
        }
        actionError = nil
        showNotice(L10n.GitHubStars.copiedCloneURL)
    }

    private func toggleTag(_ tag: GitHubStarTag, star: GitHubStar) {
        do {
            try store.toggleTag(tag.id, for: star.id)
            actionError = nil
            reconcileSelection()
        } catch {
            actionError = L10n.GitHubStars.errorMessage(error)
        }
    }

    private func addTag(to star: GitHubStar) {
        let name = newTagName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        do {
            let tag = try store.addTag(named: name)
            newTagName = ""
            let current = store.metadata(for: star.id).tagIDs
            try store.setTags(current + [tag.id], for: star.id)
            actionError = nil
            reconcileSelection()
        } catch {
            actionError = L10n.GitHubStars.errorMessage(error)
        }
    }

    private func beginRename(_ tag: GitHubStarTag) {
        tagToRename = tag
        renameTagText = tag.name
        showRenameAlert = true
    }

    private func commitRenameTag() {
        guard let tag = tagToRename else { return }
        do {
            try store.renameTag(id: tag.id, to: renameTagText)
            actionError = nil
        } catch {
            actionError = L10n.GitHubStars.errorMessage(error)
        }
        tagToRename = nil
    }

    private func compactCount(_ value: Int) -> String {
        value.formatted(.number.notation(.compactName).locale(appLanguage.resolved.locale))
    }

    private func confirmAlert(_ action: ConfirmAction) -> Alert {
        switch action {
        case .disconnect:
            return Alert(
                title: Text(L10n.GitHubStars.confirmDisconnectTitle),
                message: Text(L10n.GitHubStars.confirmDisconnectMessage),
                primaryButton: .destructive(Text(L10n.GitHubStars.menuDisconnect)) {
                    performConfirm(action)
                },
                secondaryButton: .cancel(Text(L10n.Common.cancel))
            )
        case .clearCache:
            return Alert(
                title: Text(L10n.GitHubStars.confirmClearCacheTitle),
                message: Text(L10n.GitHubStars.confirmClearCacheMessage),
                primaryButton: .destructive(Text(L10n.GitHubStars.menuClearCache)) {
                    performConfirm(action)
                },
                secondaryButton: .cancel(Text(L10n.Common.cancel))
            )
        case .clearUserData:
            return Alert(
                title: Text(L10n.GitHubStars.confirmClearUserDataTitle),
                message: Text(L10n.GitHubStars.confirmClearUserDataMessage),
                primaryButton: .destructive(Text(L10n.GitHubStars.menuClearUserData)) {
                    performConfirm(action)
                },
                secondaryButton: .cancel(Text(L10n.Common.cancel))
            )
        case .deleteTag(let tag):
            return Alert(
                title: Text(L10n.GitHubStars.tagDeleteTitle(tag.name)),
                message: Text(L10n.GitHubStars.tagDeleteMessage),
                primaryButton: .destructive(Text(L10n.GitHubStars.deleteTag)) {
                    performConfirm(action)
                },
                secondaryButton: .cancel(Text(L10n.Common.cancel))
            )
        }
    }

    private func performConfirm(_ action: ConfirmAction) {
        switch action {
        case .disconnect:
            actionError = nil
            notice = nil
            _ = store.disconnect()
        case .clearCache:
            do {
                saveTask?.cancel()
                saveTask = nil
                try store.clearCache()
                selectedRepoID = nil
                aliasDraft = ""
                noteDraft = ""
                actionError = nil
                showNotice(L10n.GitHubStars.clearedCache)
            } catch {
                actionError = L10n.GitHubStars.errorMessage(error)
            }
        case .clearUserData:
            do {
                try store.removeAllUserData()
                aliasDraft = ""
                noteDraft = ""
                newTagName = ""
                if let selectedTagID, !store.userData.tags.contains(where: { $0.id == selectedTagID }) {
                    self.selectedTagID = nil
                }
                actionError = nil
                showNotice(L10n.GitHubStars.clearedUserData)
                reconcileSelection()
            } catch {
                actionError = L10n.GitHubStars.errorMessage(error)
            }
        case .deleteTag(let tag):
            do {
                try store.deleteTag(id: tag.id)
                if selectedTagID == tag.id { selectedTagID = nil }
                actionError = nil
                reconcileSelection()
            } catch {
                actionError = L10n.GitHubStars.errorMessage(error)
            }
        }
    }
}

// MARK: - 行与小组件

private struct GitHubStarRow: View {
    let star: GitHubStar
    let metadata: GitHubStarMetadata
    let tagNames: [String]
    let isSelected: Bool
    let locale: Locale
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(metadata.alias.isEmpty ? star.fullName : metadata.alias)
                        .font(Type.label.weight(isSelected ? .semibold : .regular))
                        .foregroundStyle(Theme.rowText)
                        .lineLimit(1)
                    if star.archived {
                        Text(L10n.GitHubStars.archived)
                            .font(Type.micro.weight(.medium))
                            .foregroundStyle(Theme.warningText)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                if !metadata.alias.isEmpty {
                    Text(star.fullName)
                        .font(Type.meta)
                        .foregroundStyle(Theme.textBody)
                        .lineLimit(1)
                } else if let summary = star.summary {
                    Text(summary)
                        .font(Type.meta)
                        .foregroundStyle(Theme.textBody)
                        .lineLimit(1)
                }
                if !metaLine.isEmpty {
                    Text(metaLine)
                        .font(Type.meta)
                        .foregroundStyle(Theme.textBody)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Layout.Spacing.s)
            .padding(.vertical, 5)
            .background(isSelected ? Theme.chipFill : Color.clear,
                        in: RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius,
                                             style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var metaLine: String {
        var parts: [String] = []
        if let language = star.language, !language.isEmpty { parts.append(language) }
        parts.append("★ \(star.stargazersCount.formatted(.number.notation(.compactName).locale(locale)))")
        if !tagNames.isEmpty {
            let shown = tagNames.prefix(2).joined(separator: " / ")
            let suffix = tagNames.count > 2 ? " +\(tagNames.count - 2)" : ""
            parts.append(shown + suffix)
        }
        return parts.joined(separator: " · ")
    }
}

private struct GitHubTagChip: View {
    let title: String
    let isOn: Bool
    let action: () -> Void
    let onRename: () -> Void
    let onDelete: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                if isOn {
                    Image(systemName: "checkmark")
                        .font(Type.micro.weight(.bold))
                }
                Text(title)
                    .font(Type.label.weight(isOn ? .semibold : .regular))
                    .lineLimit(1)
            }
            .foregroundStyle(isOn ? Theme.inkInverted : Theme.textBody)
            .padding(.horizontal, Layout.Spacing.s)
            .frame(height: 22)
            .background(isOn ? Theme.ink : (hovering ? Theme.controlHoverFill : Theme.chipFill),
                        in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .contextMenu {
            Button(L10n.GitHubStars.tagRenameTitle) { onRename() }
            Button(L10n.GitHubStars.deleteTag, role: .destructive) { onDelete() }
        }
    }
}

private struct GitHubPrimaryButton: View {
    let title: String
    let enabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Type.label.weight(.semibold))
                .foregroundStyle(Theme.inkInverted)
                .padding(.horizontal, 14)
                .frame(height: 30)
                .background(Theme.ink, in: Capsule())
                .opacity(enabled ? 1 : 0.35)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}
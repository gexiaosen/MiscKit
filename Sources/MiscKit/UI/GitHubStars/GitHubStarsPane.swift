import MiscKitCore
import SwiftUI

/// GitHub 星标仓库工作区：星标列表 / 详情 / 标签管理 / 版本更新 / 设置。
/// 只有连接、同步、检查更新、加载 README/Releases 时才会访问网络。
struct GitHubStarsPane: View {
    static let contentHeight: CGFloat = 520

    private enum Page: String, CaseIterable {
        case stars
        case tags
        case releases
        case settings

        var title: String {
            switch self {
            case .stars: return L10n.GitHubStars.navStars
            case .tags: return L10n.GitHubStars.navTags
            case .releases: return L10n.GitHubStars.navReleases
            case .settings: return L10n.GitHubStars.navSettings
            }
        }

        var symbol: String {
            switch self {
            case .stars: return "star"
            case .tags: return "tag"
            case .releases: return "arrow.down.circle"
            case .settings: return "gearshape"
            }
        }
    }

    private enum Confirm: Identifiable {
        case disconnect
        case clearCache
        case clearUserData
        case unstar(Int64, String)

        var id: String {
            switch self {
            case .disconnect: return "disconnect"
            case .clearCache: return "clearCache"
            case .clearUserData: return "clearUserData"
            case .unstar(let id, _): return "unstar-\(id)"
            }
        }
    }

    @Environment(\.appLanguage) private var appLanguage
    @Environment(\.colorScheme) private var scheme
    @State private var store = GitHubStarsStore.shared

    @State private var page: Page = .stars
    @State private var selectedRepoID: Int64?

    @State private var searchText = ""
    @State private var criteria = GitHubStarsFilterCriteria()
    @State private var sortOverride: GitHubStarsSortOrder?
    @State private var ascendingOverride: Bool?
    @State private var viewOverride: GitHubStarsViewMode?
    @State private var pageIndex = 0
    @State private var keyboardRepoID: Int64?

    @State private var batchMode = false
    @State private var batchSelection: Set<Int64> = []

    @State private var tokenDraft = ""
    @State private var showTokenHelp = false
    @State private var showFilters = false
    @State private var releasesInitialSection: GitHubReleasesSection?
    @State private var confirm: Confirm?

    @State private var notice: String?
    @State private var actionError: String?
    @State private var noticeTask: Task<Void, Never>?

    @State private var didLoad = false

    @Namespace private var topTabNamespace

    @FocusState private var searchFocused: Bool
    @FocusState private var tokenFocused: Bool

    private var sort: GitHubStarsSortOrder { sortOverride ?? store.preferences.defaultSort }
    private var ascending: Bool { ascendingOverride ?? store.preferences.defaultSortAscending }
    private var viewMode: GitHubStarsViewMode { viewOverride ?? store.preferences.defaultViewMode }

    private var filteredStars: [GitHubStar] {
        store.filteredStars(search: searchText, criteria: criteria, sort: sort, ascending: ascending)
    }

    private var pageSize: Int { store.preferences.itemsPerPage }

    private var pageCount: Int {
        guard pageSize > 0 else { return 1 }
        return max(1, Int(ceil(Double(filteredStars.count) / Double(pageSize))))
    }

    private var safePageIndex: Int { min(max(pageIndex, 0), max(pageCount - 1, 0)) }

    private var pagedStars: [GitHubStar] {
        guard pageSize > 0 else { return filteredStars }
        let start = safePageIndex * pageSize
        guard start < filteredStars.count else { return [] }
        return Array(filteredStars[start..<min(start + pageSize, filteredStars.count)])
    }

    private var selectedStar: GitHubStar? {
        guard let selectedRepoID else { return nil }
        return store.stars.first { $0.id == selectedRepoID }
    }

    private var orderedStars: [GitHubStar] { filteredStars }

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
        .overlay(alignment: .bottom) {
            if let notice {
                ToastBanner(text: notice)
                    .padding(.bottom, Layout.Spacing.l)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                    .allowsHitTesting(false)
            }
        }
        .animation(GitHubMotion.animation(Layout.Motion.statusReveal), value: notice)
        .onAppear(perform: loadInitialState)
        .onDisappear(perform: tearDown)
        .onChange(of: store.hasToken) { _, connected in
            if connected {
                searchFocused = true
                afterEnterWorkspace()
            } else {
                tokenDraft = ""
                tokenFocused = true
                selectedRepoID = nil
                page = .stars
                releasesInitialSection = nil
            }
        }
        .onChange(of: store.navigationRequest) { _, request in
            if request != nil { handleNavigationRequest() }
        }
        .onChange(of: store.stars) { _, stars in
            if let id = selectedRepoID, !stars.contains(where: { $0.id == id }) {
                selectedRepoID = nil
            }
        }
        .onChange(of: searchText) { _, _ in resetPaging() }
        .onChange(of: criteria) { _, _ in resetPaging() }
        .onChange(of: pageSize) { _, _ in pageIndex = 0 }
        .onChange(of: filteredStars.map(\.id)) { _, ids in
            if pageIndex >= pageCount { pageIndex = max(pageCount - 1, 0) }
            if let keyboardRepoID, !ids.contains(keyboardRepoID) {
                self.keyboardRepoID = pagedStars.first?.id
            }
        }
        .onChange(of: pagedStars.map(\.id)) { _, ids in
            if let keyboardRepoID, !ids.contains(keyboardRepoID) {
                self.keyboardRepoID = ids.first
            }
        }
        .alert(item: $confirm) { item in
            confirmAlert(item)
        }
    }

    // MARK: - 初始与状态

    private func loadInitialState() {
        guard !didLoad else { return }
        didLoad = true
        if store.hasToken {
            searchFocused = true
            afterEnterWorkspace()
        } else {
            tokenFocused = true
        }
        handleNavigationRequest()
    }

    private func tearDown() {
        noticeTask?.cancel()
    }

    private func afterEnterWorkspace() {
        store.autoSyncIfNeeded()
        store.autoCheckReleasesIfNeeded()
    }

    private func handleNavigationRequest() {
        guard let request = store.consumeNavigationRequest() else { return }
        page = .stars
        releasesInitialSection = nil
        if let repoID = request.repoID, store.stars.contains(where: { $0.id == repoID }) {
            selectedRepoID = repoID
            return
        }
        selectedRepoID = nil
        if let search = request.search {
            searchText = search
            criteria = GitHubStarsFilterCriteria()
            pageIndex = 0
        }
        searchFocused = true
    }

    private func resetPaging() {
        pageIndex = 0
        keyboardRepoID = nil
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

    private func fail(_ error: Error) {
        actionError = L10n.GitHubStars.errorMessage(error)
    }

    private func openExternal(_ raw: String) {
        guard GitHubLinks.openGitHub(raw) else {
            actionError = L10n.Actions.invalidURL(raw)
            return
        }
        actionError = nil
    }

    private func animate(_ base: TimeInterval, _ body: () -> Void) {
        withAnimation(GitHubMotion.animation(base), body)
    }

    // MARK: - 未连接

    private var canConnect: Bool {
        !store.isConnecting && !store.isSyncing
            && !tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var connectBody: some View {
        VStack {
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: Layout.Spacing.m) {
                HStack(alignment: .center, spacing: Layout.Spacing.s) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Theme.chipFill)
                        Image(systemName: "star")
                            .font(Type.panel.weight(.semibold))
                            .foregroundStyle(Theme.ink)
                    }
                    .frame(width: 38, height: 38)
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.GitHubStars.connectTitle)
                            .font(Type.panel.weight(.semibold))
                            .foregroundStyle(Theme.rowText)
                        Text(L10n.GitHubStars.connectDetail)
                            .font(Type.label)
                            .foregroundStyle(Theme.textBody)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack(spacing: Layout.Spacing.s) {
                    SecureField(L10n.GitHubStars.tokenPlaceholder, text: $tokenDraft)
                        .textFieldStyle(.plain)
                        .font(Type.body)
                        .foregroundStyle(Theme.rowText)
                        .focused($tokenFocused)
                        .onSubmit { submitConnect() }
                        .padding(.horizontal, Layout.Spacing.s + 1)
                        .frame(height: 30)
                        .background(Theme.editWell(for: scheme),
                                    in: RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius,
                                                         style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius,
                                             style: .continuous)
                                .strokeBorder(Theme.hairline, lineWidth: 0.5)
                        }
                    GitHubPrimaryButton(title: store.isConnecting ? L10n.GitHubStars.connecting
                                          : L10n.GitHubStars.connectAction,
                                        enabled: canConnect) {
                        submitConnect()
                    }
                }
                VStack(alignment: .leading, spacing: Layout.Spacing.s) {
                    Text(L10n.GitHubStars.tokenHelp)
                        .font(Type.meta)
                        .foregroundStyle(Theme.textBody)
                        .fixedSize(horizontal: false, vertical: true)
                    if showTokenHelp {
                        Text(L10n.GitHubStars.tokenHelpDetails)
                            .font(Type.meta)
                            .foregroundStyle(Theme.textBody)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(Layout.Spacing.s + 1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .overlay {
                                RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius,
                                                 style: .continuous)
                                    .strokeBorder(Theme.hairline, lineWidth: 0.5)
                            }
                    }
                    HStack(spacing: Layout.Spacing.s) {
                        PanelTextButton(title: showTokenHelp ? L10n.GitHubStars.tokenHelpHide
                                                              : L10n.GitHubStars.tokenHelpShow) {
                            withAnimation(GitHubMotion.animation(Layout.Motion.statusReveal)) {
                                showTokenHelp.toggle()
                            }
                        }
                        Spacer(minLength: 0)
                        Button(action: openTokenPage) {
                            HStack(spacing: 3) {
                                Text(L10n.GitHubStars.tokenPage)
                                    .font(Type.label.weight(.medium))
                                Image(systemName: "arrow.up.right")
                                    .font(Type.micro.weight(.semibold))
                            }
                            .foregroundStyle(Theme.ink)
                        }
                        .buttonStyle(.plain)
                    }
                }
                if let error = store.syncError {
                    GitHubNoticeBar(text: L10n.GitHubStars.error(error),
                                    isError: error != .cancelled)
                }
            }
            .padding(Layout.Spacing.l)
            .frame(maxWidth: 480, alignment: .leading)
            .gitHubSurface()
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 已连接整体

    private var connectedBody: some View {
        VStack(spacing: Layout.Spacing.s) {
            header
                .frame(height: 30)
            Group {
                if selectedStar != nil, page == .stars {
                    detailArea
                        .transition(.opacity)
                } else {
                    pageContent
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            footer
                .frame(height: 24)
        }
    }

    @ViewBuilder
    private var pageContent: some View {
        switch page {
        case .stars:
            homeArea
        case .tags:
            GitHubTagsView(store: store,
                           onOpenRepo: { id in openRepoFromOtherPage(id) },
                           showNotice: { showNotice($0) },
                           showError: { actionError = $0 })
        case .releases:
            GitHubReleasesView(store: store,
                               onOpenRepo: { id in openRepoFromOtherPage(id) },
                               showNotice: { showNotice($0) },
                               showError: { actionError = $0 },
                               initialSection: $releasesInitialSection)
        case .settings:
            GitHubSettingsView(store: store)
        }
    }

    private func switchPage(_ target: Page) {
        animate(Layout.Motion.workspaceSwitch) {
            page = target
            selectedRepoID = nil
            releasesInitialSection = nil
            actionError = nil
            showFilters = false
            if target != .stars {
                batchMode = false
                batchSelection.removeAll()
            }
        }
    }

    private func openRepoFromOtherPage(_ id: Int64) {
        animate(Layout.Motion.workspaceSwitch) {
            page = .stars
            selectedRepoID = id
            releasesInitialSection = nil
        }
    }

    private var header: some View {
        HStack(spacing: Layout.Spacing.s) {
            topTabs
                .layoutPriority(2)

            Spacer(minLength: Layout.Spacing.xs)

            headerStatus

            if store.isSyncing {
                PanelTextButton(title: L10n.GitHubStars.cancel) { store.cancelSync() }
            } else {
                GitHubPrimaryButton(title: L10n.GitHubStars.sync, enabled: true) {
                    syncNow(forceFull: false)
                }
            }
            moreMenu
        }
    }

    private var topTabs: some View {
        HStack(spacing: 2) {
            ForEach(Page.allCases, id: \.self) { item in
                topTab(item)
            }
        }
        .padding(2)
        .background(Theme.chipFill,
                    in: RoundedRectangle(cornerRadius: Layout.Metric.segmentedTrackCornerRadius,
                                         style: .continuous))
        .fixedSize(horizontal: true, vertical: false)
    }

    private func topTab(_ item: Page) -> some View {
        let on = page == item && selectedStar == nil
        let badge = item == .releases ? store.unreadReleaseCount : 0
        return Button {
            switchPage(item)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: item.symbol)
                    .font(Type.micro.weight(.semibold))
                Text(item.title)
                    .font(Type.label.weight(on ? .semibold : .regular))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                if badge > 0 {
                    Text(badge > 99 ? "99+" : "\(badge)")
                        .font(Type.micro.weight(.bold))
                        .foregroundStyle(on ? Theme.inkInverted : Theme.inkInverted)
                        .padding(.horizontal, 4)
                        .frame(minWidth: 15, minHeight: 15)
                        .background(on ? Theme.inkInverted.opacity(0.24) : Theme.ink, in: Capsule())
                        .monospacedDigit()
                }
            }
            .foregroundStyle(on ? Theme.inkInverted : Theme.textBody)
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background {
                if on {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Theme.ink)
                        .matchedGeometryEffect(id: "topTab", in: topTabNamespace)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder
    private var headerStatus: some View {
        if store.isSyncing {
            HStack(spacing: 4) {
                ProgressView().controlSize(.mini)
                Text(L10n.GitHubStars.syncing(store.syncProgress))
                    .font(Type.meta.weight(.medium))
                    .foregroundStyle(Theme.textBody)
                    .monospacedDigit()
                    .lineLimit(1)
            }
        } else if let login = store.accountLogin, !login.isEmpty {
            Text("@\(login)")
                .font(Type.meta.weight(.medium))
                .foregroundStyle(Theme.textBody)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 110, alignment: .trailing)
                .help(L10n.GitHubStars.connected(login))
        } else {
            Text(L10n.GitHubStars.neverSynced)
                .font(Type.meta.weight(.medium))
                .foregroundStyle(Theme.textBody)
                .lineLimit(1)
        }
    }

    private var moreMenu: some View {
        Menu {
            moreMenuContent
        } label: {
            Image(systemName: "ellipsis")
                .font(Type.label)
                .foregroundStyle(Theme.textBody)
                .frame(width: 28, height: 28)
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L10n.GitHubStars.more)
        .accessibilityLabel(L10n.GitHubStars.more)
    }

    @ViewBuilder
    private var moreMenuContent: some View {
        Button(L10n.GitHubStars.forceFullSync) {
            syncNow(forceFull: true)
        }
        .disabled(store.isSyncing)
        Button(L10n.GitHubStars.checkRateLimit) {
            checkRateLimit()
        }
        Divider()
        Button(L10n.GitHubStars.menuClearCache) {
            confirm = .clearCache
        }
        .disabled(store.isSyncing)
        Button(L10n.GitHubStars.menuClearUserData) {
            confirm = .clearUserData
        }
        Divider()
        Button(L10n.GitHubStars.menuDisconnect) {
            confirm = .disconnect
        }
    }

    private var footer: some View {
        HStack(spacing: Layout.Spacing.s) {
            if showsPager {
                pagerControls
            }
            if let actionError {
                GitHubNoticeBar(text: actionError, isError: true)
            } else if let error = store.syncError {
                GitHubNoticeBar(text: L10n.GitHubStars.error(error),
                                isError: error != .cancelled)
            }
            Spacer(minLength: Layout.Spacing.s)
            if let summary = store.lastSyncSummary {
                Text(summaryText(summary))
                    .font(Type.meta)
                    .foregroundStyle(Theme.textBody)
                    .monospacedDigit()
                    .lineLimit(1)
            }
        }
        .frame(height: 24)
    }

    // MARK: - 星标主页

    private var homeArea: some View {
        VStack(spacing: Layout.Spacing.s) {
            searchToolbar
                .frame(height: 30)
            GitHubSmartBar(store: store,
                           criteria: $criteria,
                           resultText: filteredStars.count == store.stars.count
                               ? L10n.GitHubStars.resultCount(filteredStars.count)
                               : L10n.GitHubStars.resultFiltered(filteredStars.count, store.stars.count))
                .frame(height: 28)
            if batchMode {
                batchBar
                    .frame(height: 30)
                    .transition(.opacity)
            }
            homeContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var searchToolbar: some View {
        HStack(spacing: Layout.Spacing.xs) {
            GitHubSearchField(placeholder: L10n.GitHubStars.searchPlaceholder,
                              text: $searchText,
                              focus: $searchFocused)
                .frame(maxWidth: .infinity)

            GitHubToolbarButton(title: criteria.activeCount > 0
                                    ? L10n.GitHubStars.filterActive(criteria.activeCount)
                                    : L10n.GitHubStars.filterButton,
                                symbol: "line.3.horizontal.decrease",
                                isOn: criteria.activeCount > 0) {
                showFilters.toggle()
            }
            .popover(isPresented: $showFilters, arrowEdge: .bottom) {
                GitHubFilterPopover(store: store, criteria: $criteria)
            }

            Menu {
                ForEach(GitHubStarsSortOrder.allCases, id: \.self) { option in
                    Toggle(GitHubFormat.sortTitle(option), isOn: Binding(
                        get: { sort == option },
                        set: { on in
                            if on {
                                sortOverride = option
                                pageIndex = 0
                                keyboardRepoID = nil
                            }
                        }
                    ))
                }
                Divider()
                Toggle(L10n.GitHubStars.sortAscending, isOn: Binding(
                    get: { ascending },
                    set: { ascendingOverride = $0 }
                ))
            } label: {
                HStack(spacing: 5) {
                    Text(GitHubFormat.sortTitle(sort))
                        .font(Type.label)
                        .foregroundStyle(Theme.textBody)
                        .lineLimit(1)
                    Image(systemName: ascending ? "arrow.up" : "arrow.down")
                        .font(Type.micro.weight(.semibold))
                        .foregroundStyle(Theme.textBody)
                    Image(systemName: "chevron.down")
                        .font(Type.micro.weight(.semibold))
                        .foregroundStyle(Theme.textBody)
                }
                .padding(.horizontal, Layout.Spacing.s + 1)
                .frame(height: 28)
                .background(Theme.chipFill,
                            in: RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius,
                                                 style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius, style: .continuous)
                        .strokeBorder(Theme.hairline.opacity(0.65), lineWidth: 0.5)
                }
                .contentShape(RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius,
                                               style: .continuous))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(L10n.GitHubStars.sortLabel)

            GitHubIconButton(symbol: viewMode == .list ? "square.grid.2x2" : "list.bullet",
                             label: viewMode == .list ? L10n.GitHubStars.viewCard
                                                      : L10n.GitHubStars.viewList) {
                viewOverride = viewMode == .list ? .card : .list
            }
            GitHubIconButton(symbol: batchMode ? "checkmark.circle.fill" : "checkmark.circle",
                             label: batchMode ? L10n.GitHubStars.batchExit
                                              : L10n.GitHubStars.batchEnter,
                             isOn: batchMode) {
                withAnimation(GitHubMotion.animation(Layout.Motion.statusReveal)) {
                    toggleBatch()
                }
            }
        }
    }

    private var batchBar: some View {
        HStack(spacing: 4) {
            Text(L10n.GitHubStars.batchSelected(batchSelection.count))
                .font(Type.meta.weight(.semibold))
                .foregroundStyle(Theme.ink)
                .monospacedDigit()
            Spacer(minLength: 4)
            batchTextButton(L10n.GitHubStars.batchSelectPage) {
                batchSelection.formUnion(pagedStars.map(\.id))
            }
            batchTextButton(L10n.GitHubStars.batchSelectAll) {
                batchSelection = Set(filteredStars.map(\.id))
            }
            batchTextButton(L10n.GitHubStars.batchClearSelection,
                            enabled: !batchSelection.isEmpty) {
                batchSelection.removeAll()
            }
            batchTagMenu(title: L10n.GitHubStars.batchAddTag) { tag in
                batchAddTag(tag)
            }
            batchTagMenu(title: L10n.GitHubStars.batchRemoveTag) { tag in
                batchRemoveTag(tag)
            }
            batchTextButton(L10n.GitHubStars.batchSubscribe,
                            enabled: !batchSelection.isEmpty) {
                batchSetSubscribed(true)
            }
            batchTextButton(L10n.GitHubStars.batchUnsubscribe,
                            enabled: !batchSelection.isEmpty) {
                batchSetSubscribed(false)
            }
            batchTextButton(L10n.GitHubStars.batchExit) {
                withAnimation(GitHubMotion.animation(Layout.Motion.statusReveal)) {
                    toggleBatch(forceOff: true)
                }
            }
        }
        .padding(.horizontal, Layout.Spacing.s)
        .frame(height: 30)
        .background(Theme.multiSelectionFill,
                    in: RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius, style: .continuous)
                .strokeBorder(Theme.ink.opacity(0.16), lineWidth: 0.5)
        }
    }

    private func batchTextButton(_ title: String, enabled: Bool = true,
                                 action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(Type.meta.weight(.medium))
                .foregroundStyle(enabled ? Theme.ink : Theme.decorationOnly)
                .padding(.horizontal, 6)
                .frame(height: 24)
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private func batchTagMenu(title: String, action: @escaping (GitHubStarTag) -> Void) -> some View {
        let enabled = !batchSelection.isEmpty && !store.userData.tags.isEmpty
        return Menu {
            if store.userData.tags.isEmpty {
                Text(L10n.GitHubStars.batchNoTags)
            } else {
                ForEach(store.userData.tags) { tag in
                    Button(tag.name) { action(tag) }
                }
            }
        } label: {
            Text(title)
                .font(Type.meta.weight(.medium))
                .foregroundStyle(enabled ? Theme.ink : Theme.decorationOnly)
                .padding(.horizontal, 6)
                .frame(height: 24)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(!enabled)
    }

    @ViewBuilder
    private var homeContent: some View {
        if store.stars.isEmpty {
            if store.isSyncing {
                VStack(spacing: Layout.Spacing.s) {
                    ProgressView().controlSize(.small)
                    Text(L10n.GitHubStars.syncing(store.syncProgress))
                        .font(Type.label)
                        .foregroundStyle(Theme.textBody)
                        .monospacedDigit()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .gitHubSurface()
            } else {
                GitHubEmptyState(symbol: "star",
                                 title: L10n.GitHubStars.emptyNoStars,
                                 message: L10n.GitHubStars.emptyNoStarsHint,
                                 actionTitle: L10n.GitHubStars.sync) {
                    syncNow(forceFull: false)
                }
                .gitHubSurface()
            }
        } else if filteredStars.isEmpty {
            GitHubEmptyState(symbol: "line.3.horizontal.decrease.circle",
                             title: L10n.GitHubStars.emptyFilteredTitle,
                             actionTitle: L10n.GitHubStars.emptyClearAction) {
                clearSearchAndFilters()
            }
            .gitHubSurface()
        } else if criteria.smartView == .noted {
            noteCardsView
        } else if viewMode == .card {
            cardGridView
        } else {
            listView
        }
    }

    private var listView: some View {
        ScrollView {
            LazyVStack(spacing: Layout.Metric.rowSpacing) {
                ForEach(pagedStars) { star in
                    GitHubRepoRowView(star: star,
                                      metadata: store.metadata(for: star.id),
                                      tags: store.tags(for: star.id),
                                      isSelected: star.id == keyboardRepoID,
                                      isChecked: batchMode && batchSelection.contains(star.id),
                                      batchMode: batchMode,
                                      hasUnread: store.hasUnreadRelease(repoID: star.id),
                                      locale: appLanguage.locale,
                                      onToggleCheck: { toggleBatchSelection(star.id) },
                                      onOpen: { openStar(star.id) })
                    .contextMenu { unstarContextMenu(for: star) }
                }
            }
            .padding(Layout.Spacing.xs)
        }
        .scrollIndicators(.hidden)
        .gitHubSurface()
    }

    private var cardGridView: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: Layout.Spacing.m),
                                GridItem(.flexible(), spacing: Layout.Spacing.m)],
                      spacing: Layout.Spacing.m) {
                ForEach(pagedStars) { star in
                    GitHubRepoCardView(star: star,
                                       metadata: store.metadata(for: star.id),
                                       tags: store.tags(for: star.id),
                                       isChecked: batchMode && batchSelection.contains(star.id),
                                       batchMode: batchMode,
                                       hasUnread: store.hasUnreadRelease(repoID: star.id),
                                       locale: appLanguage.locale,
                                       onToggleCheck: { toggleBatchSelection(star.id) },
                                       onOpen: { openStar(star.id) })
                    .contextMenu { unstarContextMenu(for: star) }
                }
            }
            .padding(Layout.Spacing.xs + 2)
        }
        .scrollIndicators(.hidden)
        .gitHubSurface()
    }

    private var noteCardsView: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: Layout.Spacing.m),
                                GridItem(.flexible(), spacing: Layout.Spacing.m)],
                      spacing: Layout.Spacing.m) {
                ForEach(pagedStars) { star in
                    GitHubNoteCardView(star: star,
                                       metadata: store.metadata(for: star.id),
                                       tags: store.tags(for: star.id),
                                       isChecked: batchMode && batchSelection.contains(star.id),
                                       batchMode: batchMode,
                                       locale: appLanguage.locale,
                                       onToggleCheck: { toggleBatchSelection(star.id) },
                                       onOpen: { openStar(star.id) })
                    .contextMenu { unstarContextMenu(for: star) }
                }
            }
            .padding(Layout.Spacing.xs + 2)
        }
        .scrollIndicators(.hidden)
        .gitHubSurface()
    }

    private var showsPager: Bool {
        page == .stars && selectedStar == nil && !filteredStars.isEmpty
            && pageSize > 0 && pageCount > 1
    }

    private var pagerControls: some View {
        HStack(spacing: Layout.Spacing.xs) {
            GitHubIconButton(symbol: "chevron.left", label: L10n.GitHubStars.back,
                             enabled: safePageIndex > 0, size: 22) {
                pageIndex = max(safePageIndex - 1, 0)
                keyboardRepoID = nil
            }
            Text("\(safePageIndex + 1) / \(pageCount)")
                .font(Type.meta.monospacedDigit())
                .foregroundStyle(Theme.textBody)
            GitHubIconButton(symbol: "chevron.right", label: L10n.GitHubStars.nextRepo,
                             enabled: safePageIndex < pageCount - 1, size: 22) {
                pageIndex = min(safePageIndex + 1, pageCount - 1)
                keyboardRepoID = nil
            }
        }
    }

    private func summaryText(_ summary: GitHubStarsSyncSummary) -> String {
        if summary.mode != .full, summary.added == 0, summary.removed == 0 {
            return L10n.GitHubStars.syncSummaryUpToDate
        }
        return L10n.GitHubStars.syncSummaryFormat(summary.added, summary.removed, summary.total)
    }

    // MARK: - 详情

    private var detailArea: some View {
        Group {
            if let star = selectedStar {
                GitHubRepoDetailView(store: store,
                                     star: star,
                                     orderedStars: orderedStars,
                                     onBack: {
                                         animate(Layout.Motion.workspaceSwitch) {
                                             selectedRepoID = nil
                                         }
                                     },
                                     onSelectRepo: { id in
                                         animate(Layout.Motion.workspaceSwitch) {
                                             selectedRepoID = id
                                         }
                                     },
                                     onOpenTagsPage: {
                                         animate(Layout.Motion.workspaceSwitch) {
                                             page = .tags
                                             selectedRepoID = nil
                                         }
                                     },
                                     showNotice: { showNotice($0) },
                                     showError: { actionError = $0 })
                    .id(star.id)
            } else {
                Color.clear
            }
        }
    }

    // MARK: - 动作

    private func submitConnect() {
        guard canConnect else { return }
        actionError = nil
        store.startConnect(with: tokenDraft)
    }

    private func openTokenPage() {
        openExternal("https://github.com/settings/tokens")
    }

    private func syncNow(forceFull: Bool) {
        actionError = nil
        notice = nil
        store.startSync(forceFull: forceFull)
    }

    private func checkRateLimit() {
        Task { @MainActor in
            do {
                let limit = try await store.checkRateLimit()
                let reset = limit.resetAt.map { GitHubFormat.date($0, locale: appLanguage.locale, withTime: true) }
                    ?? "—"
                showNotice(L10n.GitHubStars.settingsRateLimit(limit.remaining, limit.limit, reset))
            } catch {
                fail(error)
            }
        }
    }

    private func toggleBatch(forceOff: Bool = false) {
        if forceOff || batchMode {
            batchMode = false
            batchSelection.removeAll()
        } else {
            batchMode = true
            batchSelection.removeAll()
        }
    }

    private func toggleBatchSelection(_ id: Int64) {
        if batchSelection.contains(id) {
            batchSelection.remove(id)
        } else {
            batchSelection.insert(id)
        }
    }

    @ViewBuilder
    private func unstarContextMenu(for star: GitHubStar) -> some View {
        Button(role: .destructive) {
            confirm = .unstar(star.id, star.fullName)
        } label: {
            Label(L10n.GitHubStars.unstarAction, systemImage: "star.slash")
        }
        .disabled(store.unstarringRepoIDs.contains(star.id))
    }

    private func openStar(_ id: Int64) {
        if batchMode {
            toggleBatchSelection(id)
        } else {
            animate(Layout.Motion.workspaceSwitch) {
                selectedRepoID = id
            }
        }
    }

    private func batchAddTag(_ tag: GitHubStarTag) {
        do {
            try store.addTagToRepos(tagID: tag.id, repoIDs: batchSelection)
            actionError = nil
            showNotice(L10n.GitHubStars.tagsSaved)
        } catch {
            fail(error)
        }
    }

    private func batchRemoveTag(_ tag: GitHubStarTag) {
        do {
            try store.removeTagFromRepos(tagID: tag.id, repoIDs: batchSelection)
            actionError = nil
        } catch {
            fail(error)
        }
    }

    private func batchSetSubscribed(_ subscribed: Bool) {
        do {
            try store.setSubscribed(subscribed, repoIDs: batchSelection)
            actionError = nil
        } catch {
            fail(error)
        }
    }

    private func clearSearchAndFilters() {
        searchText = ""
        criteria = GitHubStarsFilterCriteria()
        pageIndex = 0
        keyboardRepoID = nil
    }

    // MARK: - 确认弹窗

    private func confirmAlert(_ item: Confirm) -> Alert {
        switch item {
        case .disconnect:
            return Alert(
                title: Text(L10n.GitHubStars.confirmDisconnectTitle),
                message: Text(L10n.GitHubStars.confirmDisconnectMessage),
                primaryButton: .destructive(Text(L10n.GitHubStars.menuDisconnect)) {
                    performConfirm(item)
                },
                secondaryButton: .cancel(Text(L10n.Common.cancel))
            )
        case .clearCache:
            return Alert(
                title: Text(L10n.GitHubStars.confirmClearCacheTitle),
                message: Text(L10n.GitHubStars.confirmClearCacheMessage),
                primaryButton: .destructive(Text(L10n.GitHubStars.menuClearCache)) {
                    performConfirm(item)
                },
                secondaryButton: .cancel(Text(L10n.Common.cancel))
            )
        case .clearUserData:
            return Alert(
                title: Text(L10n.GitHubStars.confirmClearUserDataTitle),
                message: Text(L10n.GitHubStars.confirmClearUserDataMessage),
                primaryButton: .destructive(Text(L10n.GitHubStars.menuClearUserData)) {
                    performConfirm(item)
                },
                secondaryButton: .cancel(Text(L10n.Common.cancel))
            )
        case .unstar(_, let fullName):
            return Alert(
                title: Text(L10n.GitHubStars.unstarConfirmTitle),
                message: Text(L10n.GitHubStars.unstarConfirmMessage(fullName)),
                primaryButton: .destructive(Text(L10n.GitHubStars.unstarConfirmAction)) {
                    performConfirm(item)
                },
                secondaryButton: .cancel(Text(L10n.Common.cancel))
            )
        }
    }

    private func performConfirm(_ item: Confirm) {
        switch item {
        case .disconnect:
            actionError = nil
            notice = nil
            _ = store.disconnect()
        case .clearCache:
            do {
                try store.clearCache()
                selectedRepoID = nil
                batchSelection.removeAll()
                actionError = nil
                showNotice(L10n.GitHubStars.clearedCache)
            } catch {
                fail(error)
            }
        case .clearUserData:
            do {
                try store.removeAllUserData()
                batchSelection.removeAll()
                actionError = nil
                showNotice(L10n.GitHubStars.clearedUserData)
            } catch {
                fail(error)
            }
        case .unstar(let id, let fullName):
            actionError = nil
            Task { @MainActor in
                do {
                    try await store.unstar(repoID: id)
                    batchSelection.remove(id)
                    if selectedRepoID == id {
                        animate(Layout.Motion.workspaceSwitch) { selectedRepoID = nil }
                    }
                    actionError = nil
                    showNotice(L10n.GitHubStars.unstarDone(fullName))
                } catch {
                    fail(error)
                }
            }
        }
    }
}

// MARK: - 智能视图切换条

private struct GitHubSmartBar: View {
    let store: GitHubStarsStore
    @Binding var criteria: GitHubStarsFilterCriteria
    let resultText: String

    @Namespace private var namespace

    var body: some View {
        HStack(spacing: Layout.Spacing.s) {
            HStack(spacing: 2) {
                ForEach(GitHubStarsSmartView.allCases, id: \.self) { view in
                    smartButton(view)
                }
            }
            .padding(2)
            .background(Theme.chipFill,
                        in: RoundedRectangle(cornerRadius: Layout.Metric.segmentedTrackCornerRadius,
                                             style: .continuous))
            Spacer(minLength: Layout.Spacing.s)
            Text(resultText)
                .font(Type.meta)
                .foregroundStyle(Theme.textBody)
                .monospacedDigit()
                .lineLimit(1)
        }
    }

    private func smartButton(_ view: GitHubStarsSmartView) -> some View {
        let on = criteria.smartView == view
        let count = count(for: view)
        return Button {
            guard criteria.smartView != view else { return }
            withAnimation(GitHubMotion.animation(Layout.Motion.tabSwitch)) {
                criteria.smartView = view
            }
        } label: {
            HStack(spacing: 4) {
                Text(title(view))
                    .font(Type.label.weight(on ? .semibold : .regular))
                Text("\(count)")
                    .font(Type.label.monospacedDigit().weight(on ? .semibold : .regular))
                    .opacity(on ? 0.72 : 0.75)
            }
            .foregroundStyle(on ? Theme.inkInverted : Theme.textBody)
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background {
                if on {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Theme.ink)
                        .matchedGeometryEffect(id: "smart", in: namespace)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title(view)) \(count)")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func title(_ view: GitHubStarsSmartView) -> String {
        switch view {
        case .all: return L10n.GitHubStars.smartAll
        case .tagged: return L10n.GitHubStars.smartTagged
        case .noted: return L10n.GitHubStars.smartNoted
        case .subscribed: return L10n.GitHubStars.smartSubscribed
        case .recent: return L10n.GitHubStars.smartRecent
        }
    }

    private func count(for view: GitHubStarsSmartView) -> Int {
        switch view {
        case .all:
            return store.stars.count
        case .tagged:
            return store.stars.filter { !store.metadata(for: $0.id).tagIDs.isEmpty }.count
        case .noted:
            return store.stars.filter { store.metadata(for: $0.id).hasNote }.count
        case .subscribed:
            let subscribed = store.subscribedRepoIDs
            return store.stars.filter { subscribed.contains($0.id) }.count
        case .recent:
            let cutoff = Date().addingTimeInterval(-30 * 86_400)
            let hasAnyStarredAt = store.stars.contains { $0.starredAt != nil }
            return store.stars.filter { star in
                let timestamp = hasAnyStarredAt ? star.starredAt : (star.updatedAt ?? star.pushedAt)
                return timestamp.map { $0 >= cutoff } ?? false
            }.count
        }
    }
}

// MARK: - 列表行 / 卡片 / 笔记卡

private struct GitHubRepoRowView: View {
    let star: GitHubStar
    let metadata: GitHubStarMetadata
    let tags: [GitHubStarTag]
    let isSelected: Bool
    let isChecked: Bool
    let batchMode: Bool
    let hasUnread: Bool
    let locale: Locale
    let onToggleCheck: () -> Void
    let onOpen: () -> Void

    @State private var hovering = false

    var body: some View {
        HStack(spacing: Layout.Spacing.s) {
            if batchMode {
                Button(action: onToggleCheck) {
                    Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                        .font(Type.body)
                        .foregroundStyle(isChecked ? Theme.ink : Theme.textBody)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(metadata.displayName(star: star))
            }
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(metadata.displayName(star: star))
                            .font(Type.body.weight(.semibold))
                            .foregroundStyle(Theme.rowText)
                            .lineLimit(1)
                        if metadata.hasAlias {
                            Text(star.fullName)
                                .font(Type.meta)
                                .foregroundStyle(Theme.textBody)
                                .lineLimit(1)
                        }
                        if hasUnread {
                            GitHubBadge(text: L10n.GitHubStars.badgeNew,
                                        tint: Theme.inkInverted, fill: Theme.ink)
                        }
                        if star.archived {
                            GitHubBadge(text: L10n.GitHubStars.archived,
                                        tint: Theme.warningText, fill: Theme.warningFill)
                        }
                        Spacer(minLength: Layout.Spacing.xs)
                        HStack(spacing: 3) {
                            Image(systemName: "star")
                                .font(Type.micro)
                                .foregroundStyle(Theme.decorationOnly)
                            Text(GitHubFormat.compactCount(star.stargazersCount, locale: locale))
                                .font(Type.meta.weight(.medium))
                                .foregroundStyle(Theme.textBody)
                                .monospacedDigit()
                        }
                    }
                    secondaryLine
                    HStack(spacing: 8) {
                        if let language = star.language, !language.isEmpty {
                            HStack(spacing: 4) {
                                Circle().fill(Theme.textBody.opacity(0.55)).frame(width: 5, height: 5)
                                Text(language)
                                    .font(Type.micro)
                                    .foregroundStyle(Theme.textBody)
                            }
                        }
                        ForEach(tags.prefix(3)) { tag in
                            tagLabel(tag)
                        }
                        if tags.count > 3 {
                            Text("+\(tags.count - 3)")
                                .font(Type.micro)
                                .foregroundStyle(Theme.textBody)
                        }
                        if !star.topics.isEmpty {
                            Text(star.topics.prefix(2).map { "#\($0)" }.joined(separator: " "))
                                .font(Type.micro)
                                .foregroundStyle(Theme.textBody)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(height: 16)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, Layout.Spacing.s + 2)
        .padding(.vertical, 7)
        .background(rowBackground,
                    in: RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius, style: .continuous))
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius, style: .continuous)
                    .strokeBorder(Theme.ink.opacity(0.28), lineWidth: 1)
            }
        }
        .onHover { hovering = $0 }
        .animation(GitHubMotion.animation(Layout.Motion.hoverFeedback), value: hovering)
    }

    @ViewBuilder
    private var secondaryLine: some View {
        if metadata.hasNote {
            HStack(spacing: 4) {
                Image(systemName: "note.text")
                    .font(Type.micro)
                    .foregroundStyle(Theme.decorationOnly)
                Text(metadata.note.replacingOccurrences(of: "\n", with: " "))
                    .font(Type.meta)
                    .foregroundStyle(Theme.textBody)
                    .lineLimit(1)
            }
        } else {
            Text(star.summary ?? L10n.GitHubStars.repoNoSummary)
                .font(Type.meta)
                .foregroundStyle(Theme.textBody)
                .lineLimit(1)
        }
    }

    private func tagLabel(_ tag: GitHubStarTag) -> some View {
        HStack(spacing: 3) {
            if let symbol = GitHubTagAppearance.symbolName(for: tag.symbol) {
                Image(systemName: symbol).font(Type.micro)
            } else if let color = GitHubTagAppearance.color(for: tag.color) {
                Circle().fill(color).frame(width: 5, height: 5)
            }
            Text(tag.name).font(Type.micro)
        }
        .foregroundStyle(Theme.textBody)
        .lineLimit(1)
    }

    private var rowBackground: Color {
        if isChecked { return Theme.multiSelectionFill }
        if hovering { return Theme.controlHoverFill }
        return .clear
    }
}

private struct GitHubRepoCardView: View {
    let star: GitHubStar
    let metadata: GitHubStarMetadata
    let tags: [GitHubStarTag]
    let isChecked: Bool
    let batchMode: Bool
    let hasUnread: Bool
    let locale: Locale
    let onToggleCheck: () -> Void
    let onOpen: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: batchMode ? onToggleCheck : onOpen) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    if batchMode {
                        Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                            .font(Type.body)
                            .foregroundStyle(isChecked ? Theme.ink : Theme.textBody)
                    }
                    Text(metadata.displayName(star: star))
                        .font(Type.body.weight(.semibold))
                        .foregroundStyle(Theme.rowText)
                        .lineLimit(1)
                    if hasUnread {
                        GitHubBadge(text: L10n.GitHubStars.badgeNew,
                                    tint: Theme.inkInverted, fill: Theme.ink)
                    }
                    if star.archived {
                        GitHubBadge(text: L10n.GitHubStars.archived,
                                    tint: Theme.warningText, fill: Theme.warningFill)
                    }
                    Spacer(minLength: 0)
                }
                if metadata.hasAlias {
                    Text(star.fullName)
                        .font(Type.meta)
                        .foregroundStyle(Theme.textBody)
                        .lineLimit(1)
                }
                Text(star.summary ?? L10n.GitHubStars.repoNoSummary)
                    .font(Type.meta)
                    .foregroundStyle(Theme.textBody)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if metadata.hasNote {
                    HStack(alignment: .top, spacing: 4) {
                        Image(systemName: "note.text")
                            .font(Type.micro)
                            .foregroundStyle(Theme.decorationOnly)
                            .padding(.top, 1)
                        Text(metadata.note)
                            .font(Type.meta)
                            .foregroundStyle(Theme.rowText)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    if let language = star.language, !language.isEmpty {
                        Text(language).font(Type.micro).foregroundStyle(Theme.textBody)
                    }
                    ForEach(tags.prefix(2)) { tag in
                        HStack(spacing: 3) {
                            if let color = GitHubTagAppearance.color(for: tag.color) {
                                Circle().fill(color).frame(width: 5, height: 5)
                            }
                            Text(tag.name).font(Type.micro).foregroundStyle(Theme.textBody)
                        }
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 3) {
                        Image(systemName: "star")
                            .font(Type.micro)
                            .foregroundStyle(Theme.decorationOnly)
                        Text(GitHubFormat.compactCount(star.stargazersCount, locale: locale))
                            .font(Type.micro.weight(.medium))
                            .foregroundStyle(Theme.textBody)
                            .monospacedDigit()
                    }
                }
            }
            .padding(Layout.Spacing.s + 2)
            .frame(maxWidth: .infinity, minHeight: 124, alignment: .topLeading)
            .background(isChecked ? Theme.multiSelectionFill
                        : (hovering ? Theme.controlHoverFill : Color.clear),
                        in: RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius,
                                             style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius, style: .continuous)
                    .strokeBorder(isChecked ? Theme.ink.opacity(0.5)
                                  : (hovering ? Theme.ink.opacity(0.18) : Theme.hairline),
                                  lineWidth: 0.5)
            }
            .contentShape(RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius,
                                           style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(GitHubMotion.animation(Layout.Motion.hoverFeedback), value: hovering)
    }
}

private struct GitHubNoteCardView: View {
    let star: GitHubStar
    let metadata: GitHubStarMetadata
    let tags: [GitHubStarTag]
    let isChecked: Bool
    let batchMode: Bool
    let locale: Locale
    let onToggleCheck: () -> Void
    let onOpen: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: batchMode ? onToggleCheck : onOpen) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    if batchMode {
                        Image(systemName: isChecked ? "checkmark.circle.fill" : "circle")
                            .font(Type.body)
                            .foregroundStyle(isChecked ? Theme.ink : Theme.textBody)
                    }
                    Text(metadata.displayName(star: star))
                        .font(Type.body.weight(.semibold))
                        .foregroundStyle(Theme.rowText)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(GitHubFormat.date(metadata.updatedAt, locale: locale))
                        .font(Type.micro)
                        .foregroundStyle(Theme.textBody)
                        .monospacedDigit()
                }
                Text(metadata.hasAlias ? star.fullName : (star.summary ?? L10n.GitHubStars.repoNoSummary))
                    .font(Type.meta)
                    .foregroundStyle(Theme.textBody)
                    .lineLimit(1)
                Rectangle().fill(Theme.hairline).frame(height: 0.5)
                Text(metadata.note)
                    .font(Type.body)
                    .foregroundStyle(Theme.rowText)
                    .lineLimit(5)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    ForEach(tags.prefix(3)) { tag in
                        HStack(spacing: 3) {
                            if let color = GitHubTagAppearance.color(for: tag.color) {
                                Circle().fill(color).frame(width: 5, height: 5)
                            }
                            Text(tag.name).font(Type.micro).foregroundStyle(Theme.textBody)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
            .padding(Layout.Spacing.s + 2)
            .frame(maxWidth: .infinity, minHeight: 138, alignment: .topLeading)
            .background(isChecked ? Theme.multiSelectionFill
                        : (hovering ? Theme.controlHoverFill : Color.clear),
                        in: RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius,
                                             style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius, style: .continuous)
                    .strokeBorder(isChecked ? Theme.ink.opacity(0.5)
                                  : (hovering ? Theme.ink.opacity(0.18) : Theme.hairline),
                                  lineWidth: 0.5)
            }
            .contentShape(RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius,
                                           style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(GitHubMotion.animation(Layout.Motion.hoverFeedback), value: hovering)
    }
}

extension GitHubStarMetadata {
    func displayName(star: GitHubStar) -> String {
        hasAlias ? alias : star.fullName
    }
}

// MARK: - 筛选浮层

private struct GitHubFilterPopover: View {
    let store: GitHubStarsStore
    @Binding var criteria: GitHubStarsFilterCriteria

    @State private var topicQuery = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Layout.Spacing.m) {
                HStack {
                    Text(L10n.GitHubStars.filterTitle)
                        .font(Type.body.weight(.semibold))
                        .foregroundStyle(Theme.rowText)
                    Spacer()
                    PanelTextButton(title: L10n.GitHubStars.filterClear,
                                    enabled: criteria.hasAnyFilter) {
                        let smart = criteria.smartView
                        var cleared = GitHubStarsFilterCriteria()
                        cleared.smartView = smart
                        criteria = cleared
                    }
                }
                if languages.isEmpty, allTopics.isEmpty, store.userData.tags.isEmpty {
                    Text(L10n.GitHubStars.filterEmptyFacets)
                        .font(Type.meta)
                        .foregroundStyle(Theme.textBody)
                }
                if !languages.isEmpty {
                    facetSection(L10n.GitHubStars.filterLanguages) {
                        ForEach(languages, id: \.self) { language in
                            GitHubPillButton(title: language,
                                             isOn: criteria.languages.contains(language)) {
                                toggle(language, in: \.languages)
                            }
                        }
                    }
                }
                if !allTopics.isEmpty {
                    topicSection
                }
                if !store.userData.tags.isEmpty {
                    facetSection(L10n.GitHubStars.filterCustomTag) {
                        GitHubPillButton(title: L10n.GitHubStars.filterAll,
                                         isOn: criteria.customTagID == nil) {
                            criteria.customTagID = nil
                        }
                        ForEach(store.userData.tags) { tag in
                            GitHubPillButton(title: tag.name,
                                             isOn: criteria.customTagID == tag.id) {
                                criteria.customTagID = criteria.customTagID == tag.id ? nil : tag.id
                            }
                        }
                    }
                }
                facetSection(L10n.GitHubStars.filterMore) {
                    GitHubPillButton(title: L10n.GitHubStars.filterHasReleases,
                                     isOn: criteria.hasReleases) {
                        criteria.hasReleases.toggle()
                    }
                    GitHubPillButton(title: L10n.GitHubStars.filterHasNotes,
                                     isOn: criteria.hasNotes) {
                        criteria.hasNotes.toggle()
                    }
                    GitHubPillButton(title: L10n.GitHubStars.filterHasAlias,
                                     isOn: criteria.hasAlias) {
                        criteria.hasAlias.toggle()
                    }
                    GitHubPillButton(title: L10n.GitHubStars.filterInvert,
                                     isOn: criteria.invert) {
                        criteria.invert.toggle()
                    }
                }
            }
            .padding(Layout.Spacing.m)
        }
        .scrollIndicators(.hidden)
        .frame(width: 340, height: 380, alignment: .topLeading)
    }

    private var topicSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionHeader(L10n.GitHubStars.filterTopics,
                          trailing: L10n.GitHubStars.filterTopicTotal(allTopics.count))
            GitHubSearchField(placeholder: L10n.GitHubStars.filterTopicSearchPlaceholder,
                              text: $topicQuery)
            let listed = visibleTopics
            if listed.isEmpty {
                Text(L10n.GitHubStars.filterTopicEmpty)
                    .font(Type.meta)
                    .foregroundStyle(Theme.textBody)
            } else {
                GitHubFlowLayout {
                    ForEach(listed, id: \.self) { topic in
                        GitHubPillButton(title: "#\(topic)",
                                         isOn: criteria.topics.contains(topic)) {
                            toggle(topic, in: \.topics)
                        }
                    }
                }
            }
        }
    }

    private func sectionHeader(_ title: String, trailing: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title)
                .font(Type.meta.weight(.semibold))
                .foregroundStyle(Theme.textBody)
            Spacer(minLength: 0)
            if let trailing {
                Text(trailing)
                    .font(Type.micro)
                    .foregroundStyle(Theme.textBody)
            }
        }
    }

    private func facetSection<Content: View>(_ title: String,
                                             @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionHeader(title)
            GitHubFlowLayout {
                content()
            }
        }
    }

    private func toggle<T: Hashable>(_ value: T, in keyPath: WritableKeyPath<GitHubStarsFilterCriteria, Set<T>>) {
        if criteria[keyPath: keyPath].contains(value) {
            criteria[keyPath: keyPath].remove(value)
        } else {
            criteria[keyPath: keyPath].insert(value)
        }
    }

    private var languages: [String] {
        var counts: [String: Int] = [:]
        for star in store.stars {
            if let language = star.language, !language.isEmpty {
                counts[language, default: 0] += 1
            }
        }
        return counts.sorted { lhs, rhs in
            lhs.value != rhs.value ? lhs.value > rhs.value : lhs.key < rhs.key
        }.map(\.key)
    }

    /// 全部 Topic 按出现次数统计；界面默认只展示高频常用项，其余通过搜索查找。
    private var topicCounts: [String: Int] {
        var counts: [String: Int] = [:]
        for star in store.stars {
            for topic in Set(star.topics.map { $0.lowercased() }) where !topic.isEmpty {
                counts[topic, default: 0] += 1
            }
        }
        return counts
    }

    private var allTopics: [String] {
        topicCounts.keys.sorted()
    }

    private var popularTopics: [String] {
        let languageNames = Set(store.stars.compactMap(\.language).map { $0.lowercased() })
            .union(["golang"])
        let ignored = languageNames.union(Self.genericTopicNames)
        let ranked = topicCounts
            .filter { !ignored.contains($0.key) }
            .sorted { lhs, rhs in
                lhs.value != rhs.value ? lhs.value > rhs.value : lhs.key < rhs.key
            }
        let frequent = ranked.filter { $0.value >= 3 }.prefix(Self.popularTopicLimit).map(\.key)
        if frequent.count >= 6 { return frequent }
        return ranked.prefix(Self.popularTopicLimit).map(\.key)
    }

    private var visibleTopics: [String] {
        let query = topicQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !query.isEmpty {
            let matches = topicCounts
                .filter { $0.key.contains(query) }
                .sorted { lhs, rhs in
                    lhs.value != rhs.value ? lhs.value > rhs.value : lhs.key < rhs.key
                }
                .prefix(24)
                .map(\.key)
            let selected = criteria.topics.sorted().filter { $0.contains(query) && !matches.contains($0) }
            return matches + selected
        }
        var listed = popularTopics
        for selected in criteria.topics.sorted() where !listed.contains(selected) {
            listed.append(selected)
        }
        return listed
    }

    private static let popularTopicLimit = 12
    private static let genericTopicNames: Set<String> = [
        "open-source", "awesome", "desktop-app", "cross-platform", "utility", "gui",
    ]
}

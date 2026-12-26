import MiscKitCore
import SwiftUI

/// 更新页内的两个分区：更新流与订阅管理。订阅管理直接放在页内，不再弹 sheet。
enum GitHubReleasesSection: Hashable {
    case updates
    case subscriptions
}

struct GitHubReleasesView: View {
    let store: GitHubStarsStore
    let onOpenRepo: (Int64) -> Void
    let showNotice: (String) -> Void
    let showError: (String) -> Void
    @Binding var initialSection: GitHubReleasesSection?

    private enum Confirm: Identifiable {
        case unsubscribeAll

        var id: String { "unsubscribeAll" }
    }

    @Environment(\.appLanguage) private var appLanguage
    @Environment(\.colorScheme) private var scheme
    @State private var section: GitHubReleasesSection = .updates
    @State private var onlyUnread = false
    @State private var platformFilter: GitHubReleasePlatform?
    @State private var selectedRelease: GitHubRelease?
    @State private var confirm: Confirm?
    @State private var searchText = ""
    @State private var wasChecking = false

    private var locale: Locale { appLanguage.locale }
    private var subscribed: Set<Int64> { store.subscribedRepoIDs }

    private var subscribedUpdates: [GitHubRelease] {
        let ids = subscribed
        return store.releases.filter { ids.contains($0.repoID) }
    }

    private var availablePlatforms: [GitHubReleasePlatform] {
        var seen = Set<GitHubReleasePlatform>()
        var result: [GitHubReleasePlatform] = []
        for release in subscribedUpdates {
            for platform in release.assetPlatforms where seen.insert(platform).inserted {
                result.append(platform)
            }
        }
        return result.sorted { GitHubPlatform.title($0) < GitHubPlatform.title($1) }
    }

    private var filtered: [GitHubRelease] {
        let read = store.userData.readReleaseSet
        return subscribedUpdates.filter { release in
            if onlyUnread, read.contains(release.id) { return false }
            if let platformFilter, !release.assetPlatforms.contains(platformFilter) { return false }
            return true
        }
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
        VStack(spacing: Layout.Spacing.s) {
            toolbar
                .frame(height: 30)
            secondaryBar
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            wasChecking = store.isCheckingReleases
            applyInitialSection()
        }
        .onChange(of: initialSection) { _, _ in applyInitialSection() }
        .onChange(of: store.isCheckingReleases) { old, new in
            guard old, !new else { return }
            if let error = store.releaseError {
                if error != .cancelled { showError(L10n.GitHubStars.error(error)) }
            } else {
                showNotice(L10n.GitHubStars.releasesFinished)
            }
        }
        .sheet(item: $selectedRelease) { release in
            GitHubReleaseDetailView(store: store, release: release,
                                    showNotice: showNotice, showError: showError)
        }
        .alert(item: $confirm) { item in
            alert(item)
        }
    }

    private func applyInitialSection() {
        guard let requested = initialSection else { return }
        section = requested
        initialSection = nil
    }

    // MARK: - 顶栏

    private var toolbar: some View {
        HStack(spacing: Layout.Spacing.s) {
            GitHubSegmentedControl(items: [GitHubReleasesSection.updates, .subscriptions],
                                   title: sectionTitle,
                                   selection: $section)
            switch section {
            case .updates:
                if store.unreadReleaseCount > 0 {
                    GitHubBadge(text: L10n.GitHubStars.releasesUnreadCount(store.unreadReleaseCount),
                                tint: Theme.inkInverted, fill: Theme.ink)
                }
                Spacer(minLength: Layout.Spacing.s)
                if store.isCheckingReleases {
                    ProgressView().controlSize(.mini)
                    Text(L10n.GitHubStars.releasesChecking(store.releaseCheckProgress,
                                                           store.releaseCheckTotal))
                        .font(Type.meta)
                        .foregroundStyle(Theme.textBody)
                        .monospacedDigit()
                        .lineLimit(1)
                    PanelTextButton(title: L10n.GitHubStars.cancel) {
                        store.cancelReleaseCheck()
                    }
                } else {
                    GitHubPrimaryButton(title: L10n.GitHubStars.releasesCheck,
                                        enabled: !subscribed.isEmpty) {
                        store.startReleaseCheck()
                    }
                }
                PanelTextButton(title: L10n.GitHubStars.releasesMarkAllRead,
                                enabled: store.unreadReleaseCount > 0) {
                    do {
                        try store.markAllReleasesRead()
                        showNotice(L10n.GitHubStars.releasesMarkAllRead)
                    } catch {
                        showError(L10n.GitHubStars.errorMessage(error))
                    }
                }
                PanelTextButton(title: L10n.GitHubStars.releasesClear,
                                enabled: !store.releases.isEmpty) {
                    do {
                        try store.clearReleaseCache()
                        showNotice(L10n.GitHubStars.releasesCleared)
                    } catch {
                        showError(L10n.GitHubStars.errorMessage(error))
                    }
                }
            case .subscriptions:
                Spacer(minLength: Layout.Spacing.s)
                Text(L10n.GitHubStars.releasesSubscribedCount(store.activeSubscribedStars.count))
                    .font(Type.meta)
                    .foregroundStyle(Theme.textBody)
                    .monospacedDigit()
                PanelTextButton(title: L10n.GitHubStars.releasesUnsubscribeAll,
                                enabled: !store.activeSubscribedStars.isEmpty) {
                    confirm = .unsubscribeAll
                }
            }
        }
    }

    private func sectionTitle(_ section: GitHubReleasesSection) -> String {
        switch section {
        case .updates: return L10n.GitHubStars.navReleases
        case .subscriptions: return L10n.GitHubStars.releasesSubscriptions
        }
    }

    @ViewBuilder
    private var secondaryBar: some View {
        switch section {
        case .updates:
            HStack(spacing: 6) {
                GitHubPillButton(title: L10n.GitHubStars.releasesOnlyUnread, isOn: onlyUnread) {
                    onlyUnread.toggle()
                }
                if !availablePlatforms.isEmpty {
                    Menu {
                        Toggle(L10n.GitHubStars.releasesAllPlatforms, isOn: Binding(
                            get: { platformFilter == nil },
                            set: { on in if on { platformFilter = nil } }
                        ))
                        ForEach(availablePlatforms, id: \.self) { platform in
                            Toggle(GitHubPlatform.title(platform), isOn: Binding(
                                get: { platformFilter == platform },
                                set: { on in if on { platformFilter = platform } }
                            ))
                        }
                    } label: {
                        GitHubToolbarLabel(title: platformFilter.map(GitHubPlatform.title)
                                            ?? L10n.GitHubStars.releasesAllPlatforms,
                                           symbol: "line.3.horizontal.decrease",
                                           showsChevron: true)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }
                Spacer(minLength: Layout.Spacing.s)
                if let error = store.releaseError, error != .cancelled {
                    Text(L10n.GitHubStars.error(error))
                        .font(Type.meta)
                        .foregroundStyle(Theme.errorText)
                        .lineLimit(1)
                        .help(L10n.GitHubStars.error(error))
                }
            }
            .frame(height: 30)
        case .subscriptions:
            HStack(spacing: Layout.Spacing.s) {
                GitHubSearchField(placeholder: L10n.GitHubStars.releasesSubscriptionSearch,
                                  text: $searchText)
                    .frame(width: 240)
                Text(L10n.GitHubStars.releasesSubscriptionsHint)
                    .font(Type.meta)
                    .foregroundStyle(Theme.textBody)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(height: 30)
        }
    }

    // MARK: - 内容

    @ViewBuilder
    private var content: some View {
        switch section {
        case .updates:
            updatesContent
        case .subscriptions:
            subscriptionsContent
        }
    }

    @ViewBuilder
    private var updatesContent: some View {
        if subscribed.isEmpty {
            GitHubEmptyState(symbol: "bell.slash",
                             title: L10n.GitHubStars.releasesEmptyNoSubsTitle,
                             message: L10n.GitHubStars.releasesEmptyNoSubs,
                             actionTitle: L10n.GitHubStars.releasesSubscriptions) {
                withAnimation(GitHubMotion.animation(Layout.Motion.workspaceSwitch)) {
                    section = .subscriptions
                }
            }
            .gitHubSurface()
        } else if subscribedUpdates.isEmpty {
            if store.isCheckingReleases {
                VStack(spacing: Layout.Spacing.s) {
                    ProgressView().controlSize(.small)
                    Text(L10n.GitHubStars.releasesChecking(store.releaseCheckProgress,
                                                           store.releaseCheckTotal))
                        .font(Type.label)
                        .foregroundStyle(Theme.textBody)
                        .monospacedDigit()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .gitHubSurface()
            } else {
                GitHubEmptyState(symbol: "arrow.down.circle",
                                 title: L10n.GitHubStars.releasesEmptyNoUpdatesTitle,
                                 message: L10n.GitHubStars.releasesEmptyNoUpdates,
                                 actionTitle: L10n.GitHubStars.releasesCheck) {
                    store.startReleaseCheck()
                }
                .gitHubSurface()
            }
        } else if filtered.isEmpty {
            GitHubEmptyState(symbol: "line.3.horizontal.decrease.circle",
                             title: L10n.GitHubStars.releasesEmptyFiltered,
                             message: nil,
                             actionTitle: L10n.GitHubStars.emptyClearAction) {
                onlyUnread = false
                platformFilter = nil
            }
            .gitHubSurface()
        } else {
            ScrollView {
                LazyVStack(spacing: Layout.Metric.rowSpacing) {
                    ForEach(filtered) { release in
                        GitHubReleaseRow(release: release,
                                         unread: !store.userData.readReleaseSet.contains(release.id),
                                         locale: locale) {
                            open(release)
                        }
                    }
                }
                .padding(Layout.Spacing.xs)
            }
            .scrollIndicators(.hidden)
            .gitHubSurface()
        }
    }

    @ViewBuilder
    private var subscriptionsContent: some View {
        if store.stars.isEmpty {
            GitHubEmptyState(symbol: "star",
                             title: L10n.GitHubStars.emptyNoStars,
                             message: L10n.GitHubStars.emptyNoStarsHint)
                .gitHubSurface()
        } else if filteredStars.isEmpty {
            GitHubEmptyState(symbol: "magnifyingglass",
                             title: L10n.GitHubStars.emptyFilteredTitle)
                .gitHubSurface()
        } else {
            ScrollView {
                LazyVStack(spacing: Layout.Metric.rowSpacing) {
                    ForEach(filteredStars) { star in
                        GitHubSubscriptionRow(star: star,
                                              subscribed: store.isSubscribed(star.id),
                                              alias: store.metadata(for: star.id).alias) {
                            toggleSubscription(star.id)
                        }
                    }
                }
                .padding(Layout.Spacing.xs)
            }
            .scrollIndicators(.hidden)
            .gitHubSurface()
        }
    }

    private func toggleSubscription(_ id: Int64) {
        do {
            try store.setSubscribed(!store.isSubscribed(id), repoID: id)
        } catch {
            showError(L10n.GitHubStars.errorMessage(error))
        }
    }

    private func open(_ release: GitHubRelease) {
        if store.isSubscribed(release.repoID) {
            try? store.markReleaseRead(release.id)
        }
        selectedRelease = release
    }

    private func alert(_ item: Confirm) -> Alert {
        switch item {
        case .unsubscribeAll:
            let count = store.activeSubscribedStars.count
            return Alert(
                title: Text(L10n.GitHubStars.releasesUnsubscribeAllConfirmTitle),
                message: Text(L10n.GitHubStars.releasesUnsubscribeAllConfirmMessage(count)),
                primaryButton: .destructive(Text(L10n.GitHubStars.releasesUnsubscribeAll)) {
                    do {
                        let ids = Set(store.activeSubscribedStars.map(\.id))
                        try store.setSubscribed(false, repoIDs: ids)
                        showNotice(L10n.GitHubStars.releasesUnsubscribedAll)
                    } catch {
                        showError(L10n.GitHubStars.errorMessage(error))
                    }
                },
                secondaryButton: .cancel(Text(L10n.Common.cancel))
            )
        }
    }
}

// MARK: - 更新列表行

private struct GitHubReleaseRow: View {
    let release: GitHubRelease
    let unread: Bool
    let locale: Locale
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(release.repoFullName)
                        .font(Type.meta.weight(.medium))
                        .foregroundStyle(Theme.textBody)
                        .lineLimit(1)
                    Spacer(minLength: Layout.Spacing.s)
                    if let date = release.displayDate {
                        Text(GitHubFormat.date(date, locale: locale))
                            .font(Type.meta)
                            .foregroundStyle(Theme.textBody)
                            .monospacedDigit()
                    }
                }
                HStack(spacing: 6) {
                    Text(release.displayName)
                        .font(Type.body.weight(.semibold))
                        .foregroundStyle(Theme.rowText)
                        .lineLimit(1)
                    if unread {
                        GitHubBadge(text: L10n.GitHubStars.badgeNew,
                                    tint: Theme.inkInverted, fill: Theme.ink)
                    }
                    if release.isPrerelease {
                        GitHubBadge(text: L10n.GitHubStars.releasesPrerelease,
                                    tint: Theme.warningText, fill: Theme.warningFill)
                    }
                    Spacer(minLength: 0)
                }
                HStack(spacing: 6) {
                    Text(release.tagName)
                        .font(Type.meta)
                        .foregroundStyle(Theme.textBody)
                    if !release.assetPlatforms.isEmpty {
                        GitHubPlatformBadges(platforms: release.assetPlatforms)
                    }
                    Spacer(minLength: 0)
                }
                if !release.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(release.body.replacingOccurrences(of: "\n", with: " "))
                        .font(Type.meta)
                        .foregroundStyle(Theme.textBody)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
            .padding(.horizontal, Layout.Spacing.s + 2)
            .padding(.vertical, Layout.Spacing.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(hovering ? Theme.controlHoverFill : Color.clear,
                        in: RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(GitHubMotion.animation(Layout.Motion.hoverFeedback), value: hovering)
    }
}

// MARK: - 订阅列表行

private struct GitHubSubscriptionRow: View {
    let star: GitHubStar
    let subscribed: Bool
    let alias: String
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Layout.Spacing.s) {
                Image(systemName: subscribed ? "checkmark.circle.fill" : "circle")
                    .font(Type.body)
                    .foregroundStyle(subscribed ? Theme.ink : Theme.textBody)
                VStack(alignment: .leading, spacing: 1) {
                    Text(alias.isEmpty ? star.fullName : "\(alias) · \(star.fullName)")
                        .font(Type.label.weight(.medium))
                        .foregroundStyle(Theme.rowText)
                        .lineLimit(1)
                    Text(star.summary ?? L10n.GitHubStars.repoNoSummary)
                        .font(Type.meta)
                        .foregroundStyle(Theme.textBody)
                        .lineLimit(1)
                }
                Spacer(minLength: Layout.Spacing.s)
                if subscribed {
                    Text(L10n.GitHubStars.releasesSubscribed)
                        .font(Type.meta)
                        .foregroundStyle(Theme.textBody)
                }
            }
            .padding(.horizontal, Layout.Spacing.s + 2)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(hovering ? Theme.controlHoverFill : Color.clear,
                        in: RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(GitHubMotion.animation(Layout.Motion.hoverFeedback), value: hovering)
    }
}

// MARK: - Release 详情

struct GitHubReleaseDetailView: View {
    let store: GitHubStarsStore
    let release: GitHubRelease
    let showNotice: (String) -> Void
    let showError: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var appLanguage
    @Environment(\.colorScheme) private var scheme
    @State private var platformFilter: GitHubReleasePlatform?

    private var locale: Locale { appLanguage.locale }
    private var isSubscribed: Bool { store.isSubscribed(release.repoID) }
    private var isUnread: Bool {
        isSubscribed && !store.userData.readReleaseSet.contains(release.id)
    }

    private var assets: [GitHubReleaseAsset] {
        release.assets(for: platformFilter)
    }

    private var hasBody: Bool {
        !release.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.Spacing.m) {
            header
            metaRow
            actionRow
            bodySurface
            if !release.assets.isEmpty || !release.assetPlatforms.isEmpty {
                assetsSection
            }
        }
        .padding(Layout.Spacing.xl)
        .frame(width: 620, height: 560, alignment: .topLeading)
        .onAppear {
            if isSubscribed { try? store.markReleaseRead(release.id) }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: Layout.Spacing.s) {
            VStack(alignment: .leading, spacing: 4) {
                Text(release.repoFullName)
                    .font(Type.meta.weight(.medium))
                    .foregroundStyle(Theme.textBody)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(release.displayName)
                        .font(Type.panel.weight(.semibold))
                        .foregroundStyle(Theme.rowText)
                        .lineLimit(2)
                        .textSelection(.enabled)
                    if isUnread {
                        GitHubBadge(text: L10n.GitHubStars.badgeNew,
                                    tint: Theme.inkInverted, fill: Theme.ink)
                    }
                    if release.isPrerelease {
                        GitHubBadge(text: L10n.GitHubStars.releasesPrerelease,
                                    tint: Theme.warningText, fill: Theme.warningFill)
                    }
                }
            }
            Spacer(minLength: Layout.Spacing.s)
            PanelTextButton(title: L10n.GitHubStars.releasesDone) { dismiss() }
        }
    }

    private var metaRow: some View {
        HStack(spacing: 8) {
            Text(release.tagName)
                .font(Type.meta.weight(.semibold))
                .foregroundStyle(Theme.textBody)
            if let date = release.displayDate {
                Text("\(L10n.GitHubStars.releasesPublished) \(GitHubFormat.date(date, locale: locale, withTime: true))")
                    .font(Type.meta)
                    .foregroundStyle(Theme.textBody)
            }
            if let author = release.authorLogin, !author.isEmpty {
                Text("@\(author)")
                    .font(Type.meta)
                    .foregroundStyle(Theme.textBody)
            }
            Spacer(minLength: 0)
        }
    }

    private var actionRow: some View {
        HStack(spacing: Layout.Spacing.s) {
            GitHubPrimaryButton(title: L10n.GitHubStars.releasesOpenOnGitHub) {
                guard GitHubLinks.openGitHub(release.htmlURL) else {
                    showError(L10n.Actions.invalidURL(release.htmlURL))
                    return
                }
            }
            if isUnread {
                PanelTextButton(title: L10n.GitHubStars.releasesMarkRead) {
                    try? store.markReleaseRead(release.id)
                }
            } else {
                PanelTextButton(title: L10n.GitHubStars.releasesMarkUnread,
                                enabled: isSubscribed || store.userData.readReleaseSet.contains(release.id)) {
                    try? store.markReleaseUnread(release.id)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var bodySurface: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Layout.Spacing.s) {
                if hasBody {
                    GitHubMarkdownView(source: release.body)
                } else {
                    Text(L10n.GitHubStars.releasesBodyEmpty)
                        .font(Type.label)
                        .foregroundStyle(Theme.textBody)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(Layout.Spacing.m)
        }
        .scrollIndicators(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.contentWell(for: scheme),
                    in: RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 0.5)
        }
    }

    private var assetsSection: some View {
        VStack(alignment: .leading, spacing: Layout.Spacing.xs) {
            HStack(spacing: Layout.Spacing.s) {
                Text(L10n.GitHubStars.releasesAssets)
                    .font(Type.label.weight(.semibold))
                    .foregroundStyle(Theme.rowText)
                if !release.assetPlatforms.isEmpty {
                    GitHubPillButton(title: L10n.GitHubStars.releasesAllPlatforms,
                                     isOn: platformFilter == nil) {
                        platformFilter = nil
                    }
                    ForEach(release.assetPlatforms, id: \.self) { platform in
                        GitHubPillButton(title: GitHubPlatform.title(platform),
                                         symbol: GitHubPlatform.symbol(platform),
                                         isOn: platformFilter == platform) {
                            platformFilter = platform
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            if assets.isEmpty {
                Text(L10n.GitHubStars.releasesNoAssets)
                    .font(Type.meta)
                    .foregroundStyle(Theme.textBody)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(assets) { asset in
                            assetRow(asset)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .frame(maxHeight: 118)
            }
        }
    }

    private func assetRow(_ asset: GitHubReleaseAsset) -> some View {
        HStack(spacing: Layout.Spacing.s) {
            Image(systemName: GitHubPlatform.symbol(asset.platform))
                .font(Type.label)
                .foregroundStyle(Theme.textBody)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(asset.name)
                    .font(Type.label.weight(.medium))
                    .foregroundStyle(Theme.rowText)
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(GitHubPlatform.title(asset.platform))
                    Text(GitHubFormat.byteCount(asset.size))
                    Text(L10n.GitHubStars.releasesDownloadCount(asset.downloadCount))
                }
                .font(Type.micro)
                .foregroundStyle(Theme.textBody)
            }
            Spacer(minLength: Layout.Spacing.s)
            PanelTextButton(title: L10n.GitHubStars.releasesDownload) {
                guard GitHubLinks.openReleaseURL(asset.browserDownloadURL) else {
                    showError(L10n.Actions.invalidURL(asset.browserDownloadURL))
                    return
                }
            }
        }
        .padding(.horizontal, Layout.Spacing.s)
        .padding(.vertical, 5)
        .overlay {
            RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 0.5)
        }
    }
}
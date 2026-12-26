import AppKit
import MiscKitCore
import SwiftUI

struct GitHubRepoDetailView: View {
    let store: GitHubStarsStore
    let star: GitHubStar
    let orderedStars: [GitHubStar]
    let onBack: () -> Void
    let onSelectRepo: (Int64) -> Void
    let onOpenTagsPage: () -> Void
    let showNotice: (String) -> Void
    let showError: (String) -> Void

    private enum Tab: String, CaseIterable, Hashable {
        case overview, readme, notes, releases

        var title: String {
            switch self {
            case .overview: return L10n.GitHubStars.detailTabOverview
            case .readme: return "README"
            case .notes: return L10n.GitHubStars.detailTabNotes
            case .releases: return L10n.GitHubStars.detailTabReleases
            }
        }
    }

    private enum NoteMode: Hashable {
        case edit, preview
    }

    @Environment(\.appLanguage) private var appLanguage
    @Environment(\.colorScheme) private var scheme
    @State private var tab: Tab = .overview
    @State private var alias = ""
    @State private var newTagName = ""
    @State private var noteMode: NoteMode = .edit
    @State private var noteDraft = ""
    @State private var readmeLoading = false
    @State private var readmeError: String?
    @State private var readmeLoaded = false
    @State private var releasesLoading = false
    @State private var releasesError: String?
    @State private var releasesLoaded = false
    @State private var selectedRelease: GitHubRelease?

    private var locale: Locale { appLanguage.locale }
    private var meta: GitHubStarMetadata {
        store.metadata(for: star.id)
    }
    private var subscribed: Bool { store.isSubscribed(star.id) }

    private var currentIndex: Int? {
        orderedStars.firstIndex { $0.id == star.id }
    }
    private var previousStar: GitHubStar? {
        guard let currentIndex, currentIndex > 0 else { return nil }
        return orderedStars[currentIndex - 1]
    }
    private var nextStar: GitHubStar? {
        guard let currentIndex, currentIndex + 1 < orderedStars.count else { return nil }
        return orderedStars[currentIndex + 1]
    }

    private var aliasDirty: Bool {
        alias.trimmingCharacters(in: .whitespacesAndNewlines) != meta.alias
    }
    private var noteDirty: Bool {
        noteDraft.trimmingCharacters(in: .whitespacesAndNewlines) != meta.note
    }
    private var localReleases: [GitHubRelease] {
        store.releasesByRepo[star.id] ?? []
    }
    private var latestRelease: GitHubRelease? {
        if let cached = store.latestRelease(for: star.id) { return cached }
        return localReleases.first
    }

    var body: some View {
        VStack(spacing: Layout.Spacing.s) {
            header
            tabBar
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task(id: tab) {
            switch tab {
            case .overview:
                if latestRelease == nil, !releasesLoaded {
                    await loadReleases(force: false)
                }
            case .readme:
                loadReadme(force: false)
            case .releases:
                await loadReleases(force: false)
            case .notes:
                break
            }
        }
        .sheet(item: $selectedRelease) { release in
            GitHubReleaseDetailView(store: store, release: release,
                                    showNotice: showNotice, showError: showError)
        }
    }

    // MARK: - 顶栏

    private var header: some View {
        HStack(spacing: Layout.Spacing.s) {
            GitHubToolbarButton(title: L10n.GitHubStars.detailBack, symbol: "chevron.left") {
                onBack()
            }
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(meta.alias.isEmpty ? star.fullName : "\(meta.alias) · \(star.fullName)")
                        .font(Type.row.weight(.semibold))
                        .foregroundStyle(Theme.rowText)
                        .lineLimit(1)
                    if star.archived {
                        GitHubBadge(text: L10n.GitHubStars.archived)
                    }
                    if star.fork {
                        GitHubBadge(text: L10n.GitHubStars.repoFork)
                    }
                    if subscribed {
                        GitHubBadge(text: L10n.GitHubStars.releasesSubscribed)
                    }
                }
                Text(star.summary ?? L10n.GitHubStars.repoNoSummary)
                    .font(Type.meta)
                    .foregroundStyle(Theme.textBody)
                    .lineLimit(1)
            }
            Spacer(minLength: Layout.Spacing.s)
            GitHubIconButton(symbol: "chevron.left", label: L10n.GitHubStars.detailPrevious,
                             enabled: previousStar != nil) {
                if let previousStar { onSelectRepo(previousStar.id) }
            }
            GitHubIconButton(symbol: "chevron.right", label: L10n.GitHubStars.detailNext,
                             enabled: nextStar != nil) {
                if let nextStar { onSelectRepo(nextStar.id) }
            }
            HStack(spacing: 2) {
                GitHubDetailCopyMenu {
                    copy(star.htmlURL, message: L10n.GitHubStars.detailCopiedURL)
                } onCopyCloneURL: {
                    copy(star.cloneURL, message: L10n.GitHubStars.copiedCloneURL)
                }
                GitHubDetailOpenButton {
                    openWeb(star.htmlURL)
                }
            }
            .padding(2)
            .background(Theme.editWell(for: scheme),
                        in: RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius, style: .continuous)
                    .strokeBorder(Theme.hairline, lineWidth: 0.5)
            }
        }
        .frame(height: 32)
    }

    private var tabBar: some View {
        HStack(spacing: Layout.Spacing.s) {
            GitHubSegmentedControl(items: Tab.allCases, title: { $0.title }, selection: $tab)
            Spacer(minLength: Layout.Spacing.s)
            trailingActions
        }
        .frame(height: 30)
    }

    @ViewBuilder
    private var trailingActions: some View {
        if store.userData.metadata.first(where: { $0.repoID == star.id })?.note.isEmpty == false {
            GitHubBadge(text: L10n.GitHubStars.detailNoteBadge)
        }
        switch tab {
        case .overview:
            Text(L10n.GitHubStars.detailStats(
                star.stargazersCount.formatted(.number.locale(locale)),
                star.forksCount.formatted(.number.locale(locale))))
                .font(Type.meta)
                .foregroundStyle(Theme.textBody)
                .monospacedDigit()
        case .readme:
            PanelTextButton(title: L10n.GitHubStars.detailRefresh, enabled: !readmeLoading) {
                loadReadme(force: true)
            }
        case .releases:
            PanelTextButton(title: L10n.GitHubStars.detailRefresh, enabled: !releasesLoading) {
                Task { await loadReleases(force: true) }
            }
        case .notes:
            EmptyView()
        }
    }

    // MARK: - 内容

    @ViewBuilder
    private var content: some View {
        switch tab {
        case .overview:
            overview
        case .readme:
            readmeTab
        case .notes:
            notesTab
        case .releases:
            releasesTab
        }
    }

    private var overview: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Layout.Spacing.s) {
                aliasAndTagsCard
                subscriptionCard
                metadataCard
            }
            .padding(.trailing, 2)
        }
        .scrollIndicators(.hidden)
        .onAppear {
            alias = meta.alias
            noteDraft = meta.note
        }
        .onChange(of: store.userData.metadata) { _, _ in
            if !aliasDirty {
                alias = meta.alias
            }
            if !noteDirty {
                noteDraft = meta.note
            }
        }
    }

    private var aliasAndTagsCard: some View {
        GitHubSectionCard(L10n.GitHubStars.detailCustomTags, symbol: "tag") {
            HStack(spacing: Layout.Spacing.s) {
                Text(L10n.GitHubStars.detailAliasLabel)
                    .font(Type.label)
                    .foregroundStyle(Theme.textBody)
                    .frame(width: 44, alignment: .leading)
                TextField("", text: $alias,
                          prompt: Text(L10n.GitHubStars.aliasPlaceholder).foregroundStyle(Theme.searchHint))
                    .textFieldStyle(.plain)
                    .font(Type.label)
                    .padding(.horizontal, Layout.Spacing.s)
                    .frame(height: 30)
                    .background(Theme.editWell(for: scheme),
                                in: RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius,
                                                     style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius,
                                         style: .continuous)
                            .strokeBorder(Theme.hairline.opacity(0.7), lineWidth: 0.5)
                    }
                    .onSubmit { saveAlias() }
                if aliasDirty {
                    GitHubPrimaryButton(title: L10n.Common.save, enabled: !alias.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                        saveAlias()
                    }
                }
            }

            if store.userData.tags.isEmpty {
                Text(L10n.GitHubStars.noTags)
                    .font(Type.meta)
                    .foregroundStyle(Theme.textBody)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 82), spacing: 6, alignment: .leading)],
                          alignment: .leading, spacing: 6) {
                    ForEach(store.userData.tags) { tag in
                        GitHubTagChipView(title: tag.name, colorID: tag.color, symbolID: tag.symbol,
                                          isOn: meta.tagIDs.contains(tag.id)) {
                            toggle(tag)
                        }
                    }
                }
            }

            HStack(spacing: Layout.Spacing.s) {
                TextField("", text: $newTagName,
                          prompt: Text(L10n.GitHubStars.newTagPlaceholder).foregroundStyle(Theme.searchHint))
                    .textFieldStyle(.plain)
                    .font(Type.label)
                    .padding(.horizontal, Layout.Spacing.s)
                    .frame(width: 200, height: 28)
                    .background(Theme.editWell(for: scheme),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Theme.hairline.opacity(0.7), lineWidth: 0.5)
                    }
                    .onSubmit { addAndAssignTag() }
                PanelTextButton(title: L10n.GitHubStars.addTag,
                                enabled: !newTagName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                    addAndAssignTag()
                }
                Spacer(minLength: Layout.Spacing.s)
                PanelTextButton(title: L10n.GitHubStars.detailManageTags) { onOpenTagsPage() }
            }
        }
    }

    private var subscriptionCard: some View {
        GitHubSectionCard(L10n.GitHubStars.detailSubscription, symbol: "bell") {
            HStack(alignment: .center, spacing: Layout.Spacing.s) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(subscribed ? L10n.GitHubStars.releasesSubscribed : L10n.GitHubStars.releasesNotSubscribed)
                        .font(Type.label.weight(.medium))
                        .foregroundStyle(Theme.rowText)
                    Text(L10n.GitHubStars.detailSubscribedHint)
                        .font(Type.meta)
                        .foregroundStyle(Theme.textBody)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: Layout.Spacing.s)
                Toggle("", isOn: Binding(get: { subscribed }, set: { setSubscribed($0) }))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }

            if let latest = latestRelease {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(latest.displayName)
                            .font(Type.label.weight(.semibold))
                            .foregroundStyle(Theme.rowText)
                            .lineLimit(1)
                        if latest.isPrerelease {
                            GitHubBadge(text: L10n.GitHubStars.releasesPrerelease,
                                        tint: Theme.warningText, fill: Theme.warningFill)
                        }
                        Spacer(minLength: 0)
                        if let date = latest.displayDate {
                            Text(GitHubFormat.date(date, locale: locale))
                                .font(Type.meta)
                                .foregroundStyle(Theme.textBody)
                                .monospacedDigit()
                        }
                    }
                    Text(latest.tagName)
                        .font(Type.meta)
                        .foregroundStyle(Theme.textBody)
                }
                .padding(Layout.Spacing.s)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay {
                    RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius, style: .continuous)
                        .strokeBorder(Theme.hairline, lineWidth: 0.5)
                }
                HStack(spacing: Layout.Spacing.s) {
                    PanelTextButton(title: L10n.GitHubStars.detailViewReleases) {
                        selectedRelease = latest
                    }
                    PanelTextButton(title: L10n.GitHubStars.releasesOpenOnGitHub) {
                        guard GitHubLinks.openGitHub(latest.htmlURL) else {
                            showError(L10n.Actions.invalidURL(latest.htmlURL))
                            return
                        }
                    }
                    Spacer(minLength: 0)
                    PanelTextButton(title: L10n.GitHubStars.openReleasesOnGitHub) {
                        guard GitHubLinks.openGitHub("https://github.com/\(star.fullName)/releases") else {
                            showError(L10n.Actions.invalidURL("https://github.com/\(star.fullName)/releases"))
                            return
                        }
                    }
                }
            } else {
                Text(L10n.GitHubStars.detailNoReleaseYet)
                    .font(Type.meta)
                    .foregroundStyle(Theme.textBody)
            }
        }
    }

    private var metadataCard: some View {
        GitHubSectionCard(L10n.GitHubStars.detailMetadata, symbol: "info.circle") {
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading),
                                GridItem(.flexible(), alignment: .leading)],
                      alignment: .leading, spacing: 8) {
                metadataItem(L10n.GitHubStars.detailLanguage,
                             star.language ?? "—")
                metadataItem(L10n.GitHubStars.detailLicense,
                             star.license ?? "—")
                metadataItem(L10n.GitHubStars.detailStars,
                             star.stargazersCount.formatted(.number.locale(locale)))
                metadataItem(L10n.GitHubStars.detailForks,
                             star.forksCount.formatted(.number.locale(locale)))
                metadataItem(L10n.GitHubStars.detailTopics,
                             star.topics.isEmpty ? "—"
                                                 : star.topics.map { "#\($0)" }.joined(separator: " "))
            }
            if let homepage = star.homepage, !homepage.isEmpty {
                Rectangle().fill(Theme.hairline.opacity(0.6)).frame(height: 0.5)
                HStack(spacing: Layout.Spacing.s) {
                    Text(L10n.GitHubStars.detailHomepage)
                        .font(Type.meta)
                        .foregroundStyle(Theme.textBody)
                        .frame(width: 60, alignment: .leading)
                    Button {
                        openWeb(homepage)
                    } label: {
                        Text(homepage)
                            .font(Type.meta.weight(.medium))
                            .foregroundStyle(Theme.ink)
                            .underline()
                            .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                    .help(homepage)
                    Spacer(minLength: 0)
                }
            }
            if let pushed = star.pushedAt {
                HStack(spacing: Layout.Spacing.s) {
                    Text(L10n.GitHubStars.detailPushed)
                        .font(Type.meta)
                        .foregroundStyle(Theme.textBody)
                        .frame(width: 60, alignment: .leading)
                    Text(GitHubFormat.date(pushed, locale: locale))
                        .font(Type.meta.weight(.medium))
                        .foregroundStyle(Theme.rowText)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func metadataItem(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(label)
                .font(Type.meta)
                .foregroundStyle(Theme.textBody)
            Text(value)
                .font(Type.meta.weight(.medium))
                .foregroundStyle(Theme.rowText)
                .lineLimit(2)
                .textSelection(.enabled)
        }
    }

    // MARK: - README

    private var readmeTab: some View {
        Group {
            if readmeLoading, !readmeLoaded {
                VStack(spacing: Layout.Spacing.s) {
                    ProgressView().controlSize(.small)
                    Text(L10n.GitHubStars.detailLoadingReadme)
                        .font(Type.label)
                        .foregroundStyle(Theme.textBody)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .gitHubSurface()
            } else if let error = readmeError, !readmeLoaded {
                VStack(spacing: Layout.Spacing.s) {
                    Text(error)
                        .font(Type.label)
                        .foregroundStyle(Theme.textBody)
                        .multilineTextAlignment(.center)
                    GitHubPrimaryButton(title: L10n.GitHubStars.detailRefresh) {
                        loadReadme(force: true)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .gitHubSurface()
            } else if (store.readmeByRepo[star.id] ?? "").isEmpty {
                GitHubEmptyState(symbol: "doc.text",
                                 title: L10n.GitHubStars.detailNoReadme,
                                 actionTitle: L10n.GitHubStars.detailOpenInGitHub) {
                    openWeb(star.htmlURL)
                }
                .gitHubSurface()
            } else {
                ScrollView {
                    GitHubMarkdownView(source: store.readmeByRepo[star.id] ?? "")
                        .padding(Layout.Spacing.m)
                }
                .scrollIndicators(.hidden)
                .gitHubSurface()
            }
        }
    }

    private func loadReadme(force: Bool) {
        if !force, readmeLoaded || readmeLoading { return }
        readmeLoading = true
        readmeError = nil
        Task {
            do {
                _ = try await store.fetchReadme(for: star, force: force)
                readmeError = nil
            } catch {
                let message = L10n.GitHubStars.errorMessage(error)
                if readmeLoaded {
                    showError(message)
                } else {
                    readmeError = message
                }
            }
            readmeLoading = false
            readmeLoaded = true
        }
    }

    // MARK: - 笔记

    private var notesTab: some View {
        VStack(alignment: .leading, spacing: Layout.Spacing.s) {
            HStack(spacing: Layout.Spacing.s) {
                GitHubSegmentedControl(items: [NoteMode.edit, NoteMode.preview],
                                       title: noteModeTitle,
                                       selection: $noteMode)
                Spacer(minLength: Layout.Spacing.s)
                PanelTextButton(title: L10n.GitHubStars.detailDeleteNote,
                                enabled: !meta.note.isEmpty) {
                    deleteNote()
                }
                noteSaveButton
            }
            .frame(height: 28)

            if noteMode == .edit {
                ZStack(alignment: .topLeading) {
                    TextEditor(text: $noteDraft)
                        .font(Type.body)
                        .foregroundStyle(Theme.rowText)
                        .scrollContentBackground(.hidden)
                        .padding(Layout.Spacing.s + 2)
                    if noteDraft.isEmpty {
                        Text(L10n.GitHubStars.notePlaceholder)
                            .font(Type.body)
                            .foregroundStyle(Theme.decorationOnly)
                            .padding(Layout.Spacing.s + 7)
                            .allowsHitTesting(false)
                    }
                }
                .background(Theme.editWell(for: scheme),
                            in: RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius,
                                                 style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius, style: .continuous)
                        .strokeBorder(Theme.hairline, lineWidth: 0.5)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if noteDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text(L10n.GitHubStars.detailNotesEmpty)
                                .font(Type.body)
                                .foregroundStyle(Theme.textBody)
                        } else {
                            Text(noteDraft)
                                .font(Type.body)
                                .foregroundStyle(Theme.rowText)
                                .lineSpacing(3)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(Layout.Spacing.m)
                }
                .scrollIndicators(.hidden)
                .gitHubSurface(cornerRadius: Layout.Metric.innerCornerRadius)
            }
        }
        .onAppear {
            if !noteDirty {
                noteDraft = meta.note
            }
        }
    }

    private var noteSaveButton: some View {
        Button {
            saveNote()
        } label: {
            Text(L10n.GitHubStars.detailSave)
                .font(Type.label.weight(.semibold))
                .foregroundStyle(Theme.inkInverted)
                .padding(.horizontal, 12)
                .frame(height: 26)
                .background(Theme.ink.opacity(noteDirty ? 1 : 0.35),
                            in: RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius,
                                                 style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!noteDirty)
    }

    private func noteModeTitle(_ mode: NoteMode) -> String {
        switch mode {
        case .edit: return L10n.GitHubStars.detailEdit
        case .preview: return L10n.GitHubStars.detailPreview
        }
    }

    // MARK: - Releases

    private var releasesTab: some View {
        Group {
            if releasesLoading, localReleases.isEmpty {
                VStack(spacing: Layout.Spacing.s) {
                    ProgressView().controlSize(.small)
                    Text(L10n.GitHubStars.detailLoadingReleases)
                        .font(Type.label)
                        .foregroundStyle(Theme.textBody)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .gitHubSurface()
            } else if let error = releasesError, localReleases.isEmpty {
                VStack(spacing: Layout.Spacing.s) {
                    Text(error)
                        .font(Type.label)
                        .foregroundStyle(Theme.textBody)
                        .multilineTextAlignment(.center)
                    GitHubPrimaryButton(title: L10n.GitHubStars.detailRefresh) {
                        Task { await loadReleases(force: true) }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .gitHubSurface()
            } else if localReleases.isEmpty {
                GitHubEmptyState(symbol: "shippingbox",
                                 title: L10n.GitHubStars.detailNoReleaseYet,
                                 actionTitle: L10n.GitHubStars.openReleasesOnGitHub) {
                    openWeb("https://github.com/\(star.fullName)/releases")
                }
                .gitHubSurface()
            } else {
                ScrollView {
                    LazyVStack(spacing: Layout.Metric.rowSpacing) {
                        ForEach(localReleases) { release in
                            GitHubDetailReleaseRow(release: release, locale: locale,
                                                   unread: subscribed && !store.userData.readReleaseSet.contains(release.id)) {
                                if subscribed { try? store.markReleaseRead(release.id) }
                                selectedRelease = release
                            }
                        }
                    }
                    .padding(Layout.Spacing.xs)
                }
                .scrollIndicators(.hidden)
                .gitHubSurface()
            }
        }
    }

    private func loadReleases(force: Bool) async {
        if !force, releasesLoaded || releasesLoading { return }
        releasesLoading = true
        releasesError = nil
        do {
            _ = try await store.loadReleases(for: star, force: force)
            releasesError = nil
        } catch {
            let message = L10n.GitHubStars.errorMessage(error)
            if releasesLoaded, !localReleases.isEmpty {
                showError(message)
            } else {
                releasesError = message
            }
        }
        releasesLoading = false
        releasesLoaded = true
    }

    // MARK: - 操作

    private func saveAlias() {
        let trimmed = alias.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try store.updateMetadata(repoID: star.id, alias: trimmed, note: meta.note)
            alias = trimmed
            showNotice(L10n.GitHubStars.detailSavedTime)
        } catch {
            showError(L10n.GitHubStars.errorMessage(error))
        }
    }

    private func toggle(_ tag: GitHubStarTag) {
        do {
            try store.toggleTag(tag.id, for: star.id)
        } catch {
            showError(L10n.GitHubStars.errorMessage(error))
        }
    }

    private func addAndAssignTag() {
        let trimmed = newTagName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            let tagID: UUID
            if let existing = store.userData.tags.first(where: { $0.name == trimmed }) {
                tagID = existing.id
            } else {
                tagID = try store.addTag(named: trimmed).id
            }
            if !meta.tagIDs.contains(tagID) {
                try store.setTags(meta.tagIDs + [tagID], for: star.id)
            }
            newTagName = ""
        } catch {
            showError(L10n.GitHubStars.errorMessage(error))
        }
    }

    private func setSubscribed(_ on: Bool) {
        do {
            try store.setSubscribed(on, repoID: star.id)
        } catch {
            showError(L10n.GitHubStars.errorMessage(error))
        }
    }

    private func saveNote() {
        do {
            try store.updateMetadata(repoID: star.id, alias: meta.alias,
                                     note: noteDraft.trimmingCharacters(in: .whitespacesAndNewlines))
            showNotice(L10n.GitHubStars.detailSavedTime)
        } catch {
            showError(L10n.GitHubStars.errorMessage(error))
        }
    }

    private func deleteNote() {
        do {
            try store.updateMetadata(repoID: star.id, alias: meta.alias, note: "")
            noteDraft = ""
            showNotice(L10n.GitHubStars.detailSavedTime)
        } catch {
            showError(L10n.GitHubStars.errorMessage(error))
        }
    }

    private func copy(_ text: String, message: String) {
        ClipboardGuard.shared.write(text)
        showNotice(message)
    }

    private func openWeb(_ raw: String) {
        guard GitHubLinks.openWeb(raw) else {
            showError(L10n.Actions.invalidURL(raw))
            return
        }
    }

}

// MARK: - 复制链接菜单

private struct GitHubDetailCopyMenu: View {
    let onCopyURL: () -> Void
    let onCopyCloneURL: () -> Void

    @State private var hovering = false

    var body: some View {
        Menu {
            Button(L10n.GitHubStars.detailCopyURL) { onCopyURL() }
            Button(L10n.GitHubStars.copyCloneURL) { onCopyCloneURL() }
        } label: {
            GitHubDetailIconLabel(symbol: "square.on.square", hovering: hovering)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovering = $0 }
        .animation(GitHubMotion.animation(Layout.Motion.hoverFeedback), value: hovering)
        .help(L10n.GitHubStars.detailCopyURL)
        .accessibilityLabel(L10n.GitHubStars.detailCopyURL)
    }
}

private struct GitHubDetailOpenButton: View {
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            GitHubDetailIconLabel(symbol: "arrow.up.right.square", hovering: hovering)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(GitHubMotion.animation(Layout.Motion.hoverFeedback), value: hovering)
        .help(L10n.GitHubStars.detailOpenInGitHub)
        .accessibilityLabel(L10n.GitHubStars.detailOpenInGitHub)
    }
}

private struct GitHubDetailIconLabel: View {
    let symbol: String
    let hovering: Bool

    var body: some View {
        Image(systemName: symbol)
            .font(Type.label.weight(.medium))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(Theme.textBody)
            .frame(width: 26, height: 24)
            .background(hovering ? Theme.controlHoverFill : Color.clear,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

private struct GitHubDetailReleaseRow: View {
    let release: GitHubRelease
    let locale: Locale
    let unread: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(release.displayName)
                        .font(Type.label.weight(.semibold))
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
                    Spacer(minLength: Layout.Spacing.s)
                    if let date = release.displayDate {
                        Text(GitHubFormat.date(date, locale: locale))
                            .font(Type.meta)
                            .foregroundStyle(Theme.textBody)
                            .monospacedDigit()
                    }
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
            }
            .padding(.horizontal, Layout.Spacing.s + 2)
            .padding(.vertical, Layout.Spacing.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(hovering ? Theme.controlHoverFill : Color.clear,
                        in: RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius,
                                             style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius,
                                           style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(GitHubMotion.animation(Layout.Motion.hoverFeedback), value: hovering)
    }
}
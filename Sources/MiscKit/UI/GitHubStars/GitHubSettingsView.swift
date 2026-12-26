import MiscKitCore
import SwiftUI

/// GitHub 星标设置：只保留同步、显示、版本更新三组。
struct GitHubSettingsView: View {
    let store: GitHubStarsStore

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Layout.Spacing.s) {
                header
                panel
            }
            .padding(.trailing, 2)
        }
        .scrollIndicators(.hidden)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: Layout.Spacing.s) {
            Text(L10n.GitHubStars.settingsTitle)
                .font(Type.body.weight(.semibold))
                .foregroundStyle(Theme.rowText)
            Spacer(minLength: Layout.Spacing.s)
            Text(L10n.GitHubStars.settingsFollowApp)
                .font(Type.meta)
                .foregroundStyle(Theme.textBody)
                .lineLimit(1)
        }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionTitle(L10n.GitHubStars.settingsSectionSync)
            settingRow(L10n.GitHubStars.settingsSyncMode,
                       hint: L10n.GitHubStars.settingsSyncModeHint) {
                GitHubSegmentedControl(items: GitHubStarsSyncMode.allCases,
                                       title: GitHubFormat.syncModeTitle,
                                       selection: binding(\.syncMode),
                                       expands: true)
                    .frame(width: 248)
            }
            rowDivider
            settingRow(L10n.GitHubStars.settingsFullSyncInterval) {
                GitHubNumberStepper(value: binding(\.fullSyncIntervalDays), range: 1...365) {
                    L10n.GitHubStars.settingsDays($0)
                }
            }
            if store.preferences.syncMode != .full {
                rowDivider
                settingRow(L10n.GitHubStars.settingsSyncIntervalHours) {
                    GitHubNumberStepper(value: binding(\.syncIntervalHours), range: 1...720) {
                        "\($0) h"
                    }
                }
            }
            rowDivider
            settingRow(L10n.GitHubStars.settingsAutoSyncOnOpen) {
                toggle(binding(\.autoSyncOnOpen))
            }
            rowDivider
            syncActionRow

            sectionDivider
            sectionTitle(L10n.GitHubStars.settingsSectionDisplay)
            settingRow(L10n.GitHubStars.settingsItemsPerPage) {
                Menu {
                    ForEach([0, 20, 50, 100], id: \.self) { value in
                        Button(value == 0 ? L10n.GitHubStars.settingsItemsAll : "\(value)") {
                            store.updatePreferences { $0.itemsPerPage = value }
                        }
                    }
                } label: {
                    menuLabel(itemTitle(store.preferences.itemsPerPage), width: 92)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            rowDivider
            settingRow(L10n.GitHubStars.settingsDefaultView) {
                GitHubSegmentedControl(items: GitHubStarsViewMode.allCases,
                                       title: viewTitle,
                                       selection: binding(\.defaultViewMode),
                                       expands: true)
                    .frame(width: 156)
            }
            rowDivider
            settingRow(L10n.GitHubStars.settingsDefaultSort) {
                Menu {
                    ForEach(GitHubStarsSortOrder.allCases, id: \.self) { order in
                        Button {
                            store.updatePreferences { $0.defaultSort = order }
                        } label: {
                            if store.preferences.defaultSort == order {
                                Label(GitHubFormat.sortTitle(order), systemImage: "checkmark")
                            } else {
                                Text(GitHubFormat.sortTitle(order))
                            }
                        }
                    }
                } label: {
                    menuLabel(GitHubFormat.sortTitle(store.preferences.defaultSort), width: 118)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            rowDivider
            settingRow(L10n.GitHubStars.settingsDefaultSortAscending) {
                toggle(binding(\.defaultSortAscending))
            }

            sectionDivider
            sectionTitle(L10n.GitHubStars.settingsSectionReleases)
            settingRow(L10n.GitHubStars.settingsAutoCheckReleases,
                       hint: L10n.GitHubStars.settingsAutoCheckReleasesHint) {
                toggle(binding(\.autoCheckReleaseUpdates))
            }
        }
        .padding(.horizontal, Layout.Spacing.m)
        .padding(.vertical, Layout.Spacing.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.contentWell(for: scheme),
                    in: RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 0.5)
        }
    }

    private var syncActionRow: some View {
        HStack(spacing: Layout.Spacing.s) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.GitHubStars.settingsLastSyncSummary)
                    .font(Type.label)
                    .foregroundStyle(Theme.rowText)
                if store.isSyncing {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.mini)
                        Text(L10n.GitHubStars.syncing(store.syncProgress))
                            .font(Type.meta)
                            .foregroundStyle(Theme.textBody)
                            .monospacedDigit()
                    }
                } else if let summary = store.lastSyncSummary {
                    Text(summaryText(summary))
                        .font(Type.meta)
                        .foregroundStyle(Theme.textBody)
                        .monospacedDigit()
                } else {
                    Text(L10n.GitHubStars.neverSynced)
                        .font(Type.meta)
                        .foregroundStyle(Theme.textBody)
                }
            }
            Spacer(minLength: Layout.Spacing.s)
            if store.isSyncing {
                PanelTextButton(title: L10n.GitHubStars.cancel) { store.cancelSync() }
            } else {
                GitHubPrimaryButton(title: L10n.GitHubStars.settingsSyncNow, enabled: store.hasToken) {
                    store.startSync()
                }
            }
        }
        .padding(.vertical, 9)
        .frame(minHeight: 40)
    }

    @ViewBuilder
    private func toggle(_ value: Binding<Bool>) -> some View {
        Toggle("", isOn: value)
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title)
            .font(Type.meta.weight(.semibold))
            .foregroundStyle(Theme.textBody)
            .padding(.top, Layout.Spacing.m)
            .padding(.bottom, Layout.Spacing.xs)
    }

    private var sectionDivider: some View {
        Rectangle()
            .fill(Theme.hairline)
            .frame(height: 0.5)
            .padding(.top, Layout.Spacing.xs)
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(Theme.hairline.opacity(0.6))
            .frame(height: 0.5)
    }

    private func settingRow<Control: View>(_ title: String, hint: String? = nil,
                                           @ViewBuilder control: () -> Control) -> some View {
        HStack(alignment: .center, spacing: Layout.Spacing.m) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(Type.label)
                    .foregroundStyle(Theme.rowText)
                if let hint, !hint.isEmpty {
                    Text(hint)
                        .font(Type.meta)
                        .foregroundStyle(Theme.textBody)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: Layout.Spacing.s)
            control()
        }
        .padding(.vertical, 8)
        .frame(minHeight: 40)
    }

    private func menuLabel(_ title: String, width: CGFloat) -> some View {
        HStack(spacing: 5) {
            Text(title)
                .font(Type.label)
                .foregroundStyle(Theme.rowText)
                .lineLimit(1)
            Spacer(minLength: 0)
            Image(systemName: "chevron.up.chevron.down")
                .font(Type.micro.weight(.semibold))
                .foregroundStyle(Theme.textBody)
        }
        .padding(.horizontal, Layout.Spacing.s + 1)
        .frame(width: width, height: 28)
        .background(Theme.editWell(for: scheme),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Theme.hairline.opacity(0.7), lineWidth: 0.5)
        }
    }

    private func viewTitle(_ mode: GitHubStarsViewMode) -> String {
        switch mode {
        case .list: return L10n.GitHubStars.viewList
        case .card: return L10n.GitHubStars.viewCard
        }
    }

    private func itemTitle(_ value: Int) -> String {
        value == 0 ? L10n.GitHubStars.settingsItemsAll : "\(value)"
    }

    private func summaryText(_ summary: GitHubStarsSyncSummary) -> String {
        if summary.mode != .full, summary.added == 0, summary.removed == 0 {
            return L10n.GitHubStars.syncSummaryUpToDate
        }
        return L10n.GitHubStars.syncSummaryFormat(summary.added, summary.removed, summary.total)
    }

    private func binding<T>(_ keyPath: WritableKeyPath<GitHubStarsPreferences, T>) -> Binding<T> {
        Binding(
            get: { store.preferences[keyPath: keyPath] },
            set: { newValue in
                store.updatePreferences { $0[keyPath: keyPath] = newValue }
            }
        )
    }
}
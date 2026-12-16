import MiscKitCore
import SwiftUI

/// 设置「功能」页：按类别分组 + 一句话说明，解决 15 个功能翻很久的问题。
///
/// 清单从 `ToolRegistry` 现取、词从 `TriggerDescriptor` 现读，不在这里手写第二张表 ——
/// 工具加一个词，这页自己就多一个 chip；分组和说明来自 `FeatureCatalog`。
struct FeaturesPane: View {
    @Bindable var settings: AppSettings
    @Environment(\.appLanguage) private var appLanguage

    private struct Row: Identifiable {
        let id: ToolID
        let title: String
        let symbol: String
        let summary: String
        let words: [String]
        let group: FeatureGroup
        let isOn: Bool
    }

    private static let maxVisibleKeywords = 4

    private var rows: [Row] {
        ToolRegistry.shared.tools.map { tool in
            Row(id: tool.id,
                title: tool.title,
                symbol: tool.symbol,
                summary: FeatureCatalog.summary(for: tool.id),
                words: tool.triggers.flatMap(\.keywordWords),
                group: FeatureCatalog.group(for: tool.id),
                isOn: settings.isEnabled(tool.id))
        }
    }

    var body: some View {
        let _ = appLanguage
        Form {
            ForEach(FeatureCatalog.order) { group in
                let members = rows.filter { $0.group == group }
                if !members.isEmpty {
                    Section {
                        ForEach(members) { row in
                            featureRow(row)
                        }
                    } header: {
                        HStack(spacing: Layout.Spacing.s) {
                            Text(group.title)
                            Spacer(minLength: 0)
                            Text("\(members.filter(\.isOn).count)/\(members.count)")
                                .monospacedDigit()
                        }
                        .font(Type.meta.weight(.semibold))
                        .foregroundStyle(Theme.secondaryText)
                    }
                }
            }

            if settings.isEnabled(.otp) {
                Section(L10n.OTP.KeyReminder.title) {
                    Picker(L10n.OTP.KeyReminder.title, selection: $settings.otpKeyReminderDays) {
                        ForEach(OTPKeyReminder.daysChoices, id: \.self) { days in
                            Text(L10n.OTP.KeyReminder.days(days)).tag(days)
                        }
                    }
                    .id("picker-otp-key-reminder-\(appLanguage.resolved.rawValue)")
                    Text(L10n.OTP.KeyReminder.detail)
                        .font(Type.meta)
                        .foregroundStyle(Theme.secondaryText)
                }
                Section(L10n.OTP.Appearance.title) {
                    Toggle(L10n.OTP.Appearance.siteBadges, isOn: $settings.otpSiteBadgesEnabled)
                    Text(L10n.OTP.Appearance.siteBadgesDetail)
                        .font(Type.meta)
                        .foregroundStyle(Theme.secondaryText)
                }
                Section(L10n.OTP.Backup.title) {
                    OTPBackupSettingsContent(settings: settings)
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder
    private func featureRow(_ row: Row) -> some View {
        LabeledContent {
            Toggle(L10n.Common.enable, isOn: binding(for: row.id))
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityLabel(row.title)
        } label: {
            HStack(alignment: .top, spacing: Layout.Spacing.m) {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Theme.toolTint(row.id))
                    .frame(width: 26, height: 26)
                    .overlay {
                        Image(systemName: row.symbol)
                            .font(Type.label.weight(.semibold))
                            .foregroundStyle(Theme.onTint)
                    }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Layout.Spacing.xs) {
                    HStack(alignment: .firstTextBaseline, spacing: Layout.Spacing.s) {
                        Text(row.title)
                            .font(Type.body.weight(.medium))
                            .foregroundStyle(Theme.rowText)
                            .fixedSize()
                        if !row.summary.isEmpty {
                            Text(row.summary)
                                .font(Type.meta)
                                .foregroundStyle(Theme.secondaryText)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .help(row.summary)
                        }
                    }
                    keywordChips(row.words)
                }
            }
        }
    }

    private func keywordChips(_ words: [String]) -> some View {
        let visible = Array(words.prefix(Self.maxVisibleKeywords))
        let remaining = words.count - visible.count
        let full = words.isEmpty ? L10n.Features.noKeywords : words.joined(separator: " · ")
        return HStack(spacing: Layout.Spacing.xs) {
            if words.isEmpty {
                word(L10n.Features.noKeywords, dimmed: true)
            } else {
                ForEach(Array(visible.enumerated()), id: \.offset) { _, text in
                    word(text, dimmed: false)
                }
                if remaining > 0 {
                    word("+\(remaining)", dimmed: true)
                }
            }
        }
        .help(full)
    }

    private func word(_ text: String, dimmed: Bool) -> some View {
        Text(text)
            .font(Type.meta)
            .foregroundStyle(dimmed ? Theme.decorationOnly : Theme.textBody)
            .padding(.horizontal, Layout.Spacing.s)
            .padding(.vertical, 2)
            .background(Theme.keycapFill,
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }

    /// 开关只认 `AppSettings.isEnabled` 这一处；视图不许自己比对 `disabledTools` 数组。
    private func binding(for id: ToolID) -> Binding<Bool> {
        Binding(get: { settings.isEnabled(id) },
                set: { settings.setEnabled(id, $0) })
    }
}
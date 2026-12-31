import MiscKitCore
import SwiftUI

struct PermissionsSettingsContent: View {
    @Environment(\.appLanguage) private var appLanguage
    @State private var permissions = PermissionCenter.shared

    var body: some View {
        let _ = appLanguage
        Group {
            row(title: L10n.Permissions.InputMonitoring.title,
                state: permissions.inputMonitoring,
                pane: .inputMonitoring,
                detail: L10n.Permissions.InputMonitoring.detail,
                prompt: permissions.promptInputMonitoring)
            row(title: L10n.Permissions.ScreenRecording.title,
                state: permissions.screenRecording,
                pane: .screenRecording,
                detail: L10n.Permissions.ScreenRecording.detail,
                prompt: permissions.promptScreenRecording)
            row(title: L10n.Permissions.Notifications.title,
                state: permissions.notifications,
                pane: .notifications,
                detail: L10n.Permissions.Notifications.detail,
                prompt: permissions.promptNotifications)
            // 文件授权状态没有公开 API，不伪造状态，只给系统设置回入口。
            LabeledContent(L10n.Permissions.Files.title) {
                HStack(spacing: Layout.Spacing.m) {
                    Text(L10n.Permissions.Files.detail)
                        .font(Type.label)
                        .foregroundStyle(Theme.secondaryText)
                    MKButton(title: L10n.Common.openSettings, kind: .secondary) {
                        permissions.openSettings(.filesAndFolders)
                    }
                }
            }
            .help(L10n.Permissions.Files.help)
            HStack {
                Spacer(minLength: 0)
                MKButton(title: L10n.Permissions.refresh, kind: .secondary) { permissions.refresh() }
            }
        }
        .onAppear { permissions.refresh() }
    }

    @ViewBuilder
    private func row(title: String, state: PermissionState, pane: PermissionPane,
                     detail: String, prompt: @escaping () -> Void) -> some View {
        LabeledContent(title) {
            HStack(spacing: Layout.Spacing.m) {
                Text(state.label)
                    .font(Type.label)
                    .foregroundStyle(state.isGranted ? Theme.ink : Theme.secondaryText)
                switch state {
                case .notDetermined:
                    MKButton(title: L10n.Permissions.request, kind: .secondary) { prompt() }
                case .denied:
                    MKButton(title: L10n.Common.openSettings, kind: .secondary) {
                        permissions.openSettings(pane)
                    }
                case .granted, .unavailableOnThisOS:
                    EmptyView()
                }
            }
        }
        .help(detail)
    }
}

/// 喝水 / 站立两套计划的完整设置。改完立刻广播重排，不用等下一次对齐。
struct ReminderSettingsPane: View {
    @Bindable var settings: ReminderPreferences
    @Environment(\.appLanguage) private var appLanguage
    @State private var newBlacklistEntry = ""
    @State private var blacklistError: String?

    var body: some View {
        let _ = appLanguage
        Form {
            Section {
                FeatureKeywordEditor(toolID: .reminder)
            } header: {
                FeatureKeywordSectionHeader(toolID: .reminder)
            }
            Section(L10n.Reminder.Settings.screenSection) {
                Text(L10n.Reminder.Settings.screenDesc)
                    .font(Type.label)
                    .foregroundStyle(Theme.secondaryText)
                Text(L10n.Reminder.Settings.menuBarHint)
                    .font(Type.label)
                    .foregroundStyle(Theme.secondaryText)
                MKButton(title: L10n.Reminder.Settings.preview, kind: .secondary) { preview() }
            }
            ForEach(ReminderKind.allCases) { kind in
                planSection(kind)
            }
            Section(L10n.Reminder.Settings.dndSection) {
                ForEach(settings.reminderSuppressionBlacklist, id: \.self) { bundleID in
                    LabeledContent(bundleID) {
                        MKButton(title: L10n.Common.remove, kind: .text, destructive: true) {
                            settings.reminderSuppressionBlacklist.removeAll { $0 == bundleID }
                        }
                    }
                }
                HStack(spacing: Layout.Spacing.s) {
                    MKTextField(text: $newBlacklistEntry,
                                placeholder: L10n.Reminder.Settings.blacklistPlaceholder,
                                label: L10n.Reminder.Settings.blacklistPlaceholder)
                    MKButton(title: L10n.Common.add, kind: .secondary) {
                        let trimmed = newBlacklistEntry.trimmingCharacters(in: .whitespaces)
                        guard !trimmed.isEmpty else {
                            blacklistError = L10n.Reminder.Settings.emptyBlacklist
                            return
                        }
                        guard !settings.reminderSuppressionBlacklist.contains(trimmed) else {
                            blacklistError = L10n.Reminder.Settings.duplicateBlacklist(trimmed)
                            return
                        }
                        settings.reminderSuppressionBlacklist.append(trimmed)
                        newBlacklistEntry = ""
                        blacklistError = nil
                    }
                }
                .onChange(of: newBlacklistEntry) { _, _ in blacklistError = nil }
                if let error = blacklistError {
                    Text(error).font(Type.label).foregroundStyle(Theme.errorText)
                }
                Text(L10n.Reminder.Settings.dndFooter)
                    .font(Type.label)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder
    private func planSection(_ kind: ReminderKind) -> some View {
        let plan = settings.plan(for: kind)
        Section(kind.label) {
            Toggle(L10n.Common.enable, isOn: boolBinding(kind, \.enabled))
                .toggleStyle(.inkSwitch)
            minuteField(L10n.Reminder.Settings.interval, kind: kind, \.intervalMinutes, range: 5...240, step: 5)
            timeField(L10n.Reminder.Settings.windowStart, kind: kind, \.windowStart)
            timeField(L10n.Reminder.Settings.windowEnd, kind: kind, \.windowEnd)
            Toggle(L10n.Reminder.Settings.skipWeekends, isOn: boolBinding(kind, \.skipWeekends))
                .toggleStyle(.inkSwitch)
            minuteField(L10n.Reminder.Settings.snooze, kind: kind, \.snoozeMinutes, range: 1...60, step: 1)
            if !plan.windowIsValid {
                Text(L10n.Reminder.Settings.invalidWindow).font(Type.label)
                    .foregroundStyle(Theme.errorText)
            }
        }
    }

    private func boolBinding(_ kind: ReminderKind,
                             _ keyPath: WritableKeyPath<ReminderPlan, Bool>) -> Binding<Bool> {
        Binding(get: { settings.plan(for: kind)[keyPath: keyPath] },
                set: { value in set(kind) { plan in plan[keyPath: keyPath] = value } })
    }

    /// 时段两端：自绘数字框（`HH:mm`），与间隔 / 稍后提醒同一个 32 × 96 的壳，左右天然对齐。
    private func timeField(_ title: String, kind: ReminderKind,
                           _ keyPath: WritableKeyPath<ReminderPlan, MinuteOfDay>) -> some View {
        LabeledContent(title) {
            MKNumberStepper(value: minuteOfDayBinding(kind, keyPath),
                            range: 0...(24 * 60 - 1),
                            label: title,
                            display: { MinuteOfDay(minutes: $0).display },
                            parse: Self.parseTime)
        }
    }

    private func minuteOfDayBinding(_ kind: ReminderKind,
                                    _ keyPath: WritableKeyPath<ReminderPlan, MinuteOfDay>) -> Binding<Int> {
        Binding(get: { settings.plan(for: kind)[keyPath: keyPath].minutes },
                set: { value in
                    set(kind) { plan in plan[keyPath: keyPath] = MinuteOfDay(minutes: value) }
                })
    }

    /// 「可输入 + 可点按」的分钟框：改 240 分钟不该点 47 下；范围沿用原 Stepper 的。
    private func minuteField(_ title: String, kind: ReminderKind,
                             _ keyPath: WritableKeyPath<ReminderPlan, Int>,
                             range: ClosedRange<Int>, step: Int) -> some View {
        LabeledContent(title) {
            MKNumberStepper(value: intBinding(kind, keyPath, in: range),
                            range: range,
                            step: step,
                            label: title)
        }
    }

    private func intBinding(_ kind: ReminderKind, _ keyPath: WritableKeyPath<ReminderPlan, Int>,
                            in range: ClosedRange<Int>) -> Binding<Int> {
        Binding(get: { settings.plan(for: kind)[keyPath: keyPath] },
                set: { value in
                    set(kind) { plan in plan[keyPath: keyPath] = min(max(value, range.lowerBound),
                                                                    range.upperBound) }
                })
    }

    /// 预览不写统计也不改下一次触发：两个回调都留空，只验形状与点击。
    private func preview() {
        ReminderOverlayController.shared.show(
            kind: .water,
            snoozeMinutes: settings.plan(for: .water).snoozeMinutes,
            onComplete: {},
            onSnooze: {}
        )
    }

    private func set(_ kind: ReminderKind, _ mutate: (inout ReminderPlan) -> Void) {
        var plan = settings.plan(for: kind)
        mutate(&plan)
        settings.setPlan(plan)
        NotificationCenter.default.post(name: .misckitReminderSettingsChanged, object: nil)
    }

    /// 时间框的解析口径：`HH:mm`（如 09:05）或纯分钟数（0–1439），其余视为无效、还原旧值。
    private static func parseTime(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        if parts.count == 2,
           let hour = Int(parts[0]), let minute = Int(parts[1]),
           (0..<24).contains(hour), (0..<60).contains(minute) {
            return hour * 60 + minute
        }
        if parts.count == 1, let raw = Int(parts[0]), (0..<(24 * 60)).contains(raw) {
            return raw
        }
        return nil
    }
}

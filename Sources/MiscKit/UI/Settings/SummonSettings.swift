import AppKit
import Carbon.HIToolbox
import MiscKitCore
import SwiftUI

/// 通用设置里的「唤起面板」区：唤起方式、唤起快捷键/双击修饰键与输入监控状态。
/// 只保留面板唤起本身；原先挂在「快捷键」页下的应用、Hosts 段、验证码动作键已全部移除。
struct SummonSettingsSection: View {
    @Bindable var settings: AppSettings
    @Environment(\.appLanguage) private var appLanguage
    @State private var hotkeys = HotkeyCenter.shared
    @State private var permissions = PermissionCenter.shared
    @State private var recording = false
    @State private var localError: String?
    @State private var monitor: Any?

    var body: some View {
        // 语言切换后整页要跟着重算：显式读一次当前语言建立依赖（见 GeneralPane 注释）。
        let _ = appLanguage
        Group {
            MKSegmented(items: SummonMode.allCases,
                        title: { $0.label },
                        selection: $settings.summonMode,
                        expands: true)

            switch settings.summonMode {
            case .combo:
                LabeledContent {
                    HStack(spacing: Layout.Spacing.m) {
                        Text(recording ? L10n.Shortcuts.pressKeys : settings.summonCombo.displayString)
                            .font(Type.rounded(.body).weight(.medium))
                            .frame(minWidth: 96, alignment: .trailing)
                        MKButton(title: recording ? L10n.Common.cancel : L10n.Shortcuts.rerecord,
                                 kind: .secondary) {
                            toggleRecording()
                        }
                        MKButton(title: L10n.Common.restoreDefault, kind: .secondary) {
                            restoreDefaultCombo()
                        }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L10n.Hotkey.Target.panel)
                        if let error = hotkeys.errors[HotkeyKeys.summon] {
                            Text(error)
                                .font(Type.label)
                                .foregroundStyle(Theme.errorText)
                        }
                    }
                }
            case .doubleTap:
                LabeledContent(L10n.Shortcuts.doubleTap) {
                    HStack(spacing: Layout.Spacing.m) {
                        MKDropdown(items: ModifierKey.allCases,
                                   title: { $0.label },
                                   selection: $settings.summonDoubleTapModifier,
                                   label: L10n.Shortcuts.modifier)
                            .frame(width: 150)
                        MKButton(title: L10n.Common.restoreDefault, kind: .secondary) {
                            restoreDefaultModifier()
                        }
                    }
                }
                LabeledContent(L10n.Shortcuts.fallbackCombo) {
                    Text(L10n.Shortcuts.fallbackAvailable(settings.summonCombo.displayString))
                        .font(Type.label)
                        .foregroundStyle(Theme.secondaryText)
                }
                inputMonitoringRow
            }

            if let localError {
                Text(localError).font(Type.label).foregroundStyle(Theme.errorText)
            }
        }
        .task(id: settings.summonMode) {
            stopRecording()
            guard settings.summonMode == .doubleTap else { return }
            permissions.refresh()
            // 即使状态显示 denied 也请求一次：IOHIDRequestAccess 会把 MiscKit 加入
            // 系统设置的「输入监控」列表，否则用户在那里找不到它。
            if permissions.inputMonitoring != .granted {
                permissions.promptInputMonitoring()
            }
        }
        .onDisappear { stopRecording() }
    }

    @ViewBuilder
    private var inputMonitoringRow: some View {
        if permissions.inputMonitoring == .granted {
            LabeledContent(L10n.Shortcuts.status) {
                Text(L10n.Shortcuts.inputMonitoringGranted(settings.summonDoubleTapModifier.symbol))
                    .font(Type.label)
                    .foregroundStyle(Theme.secondaryText)
            }
        } else {
            VStack(alignment: .leading, spacing: Layout.Spacing.s) {
                Text(L10n.Shortcuts.inputMonitoringMissing(settings.summonCombo.displayString))
                    .font(Type.label)
                    .foregroundStyle(Theme.warningText)
                HStack(spacing: Layout.Spacing.m) {
                    MKButton(title: L10n.Permissions.request, kind: .secondary) {
                        permissions.promptInputMonitoring()
                    }
                    MKButton(title: L10n.Common.openSystemSettings, kind: .secondary) {
                        permissions.openSettings(.inputMonitoring)
                    }
                    MKButton(title: L10n.Permissions.refresh, kind: .secondary) {
                        permissions.refresh()
                    }
                }
                Text(L10n.Shortcuts.inputMonitoringHint)
                    .font(Type.meta)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
    }

    private func restoreDefaultCombo() {
        stopRecording()
        localError = nil
        settings.summonCombo = .defaultSummon
    }

    private func restoreDefaultModifier() {
        stopRecording()
        localError = nil
        settings.summonDoubleTapModifier = .option
    }

    // MARK: 录制唤起键

    private func toggleRecording() {
        if recording {
            stopRecording()
            return
        }
        recording = true
        localError = nil
        // 录制期间先放开唤起键：否则按回原组合会直接触发面板，录不到按键。
        hotkeys.unregister(key: HotkeyKeys.summon)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            handle(event)
            return nil
        }
    }

    private func stopRecording() {
        guard recording else { return }
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        hotkeys.register(key: HotkeyKeys.summon, combo: settings.summonCombo)
    }

    private func handle(_ event: NSEvent) {
        if event.type == .keyDown, Int(event.keyCode) == kVK_Escape {
            stopRecording()
            return
        }
        guard recording, event.type == .keyDown,
              let combo = HotkeyCombo(event: event)
        else { return }

        if settings.summonCombo == combo {
            stopRecording()
            return
        }
        settings.summonCombo = combo
        if !hotkeys.register(key: HotkeyKeys.summon, combo: combo) {
            localError = hotkeys.errors[HotkeyKeys.summon] ?? L10n.Shortcuts.registerFailed(combo.displayString)
            settings.summonCombo = .defaultSummon
        } else {
            localError = nil
        }
        stopRecording()
    }
}

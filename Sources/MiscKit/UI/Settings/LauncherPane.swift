import MiscKitCore
import SwiftUI

/// 启动器外观与行为；通用页不再混放面板细节。
struct LauncherPane: View {
    @Bindable var settings: AppSettings
    @Environment(\.appLanguage) private var appLanguage
    @State private var previewOn = false

    private func labeled(_ title: String, _ value: Double) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value, format: .number.precision(.fractionLength(2)))
                .foregroundStyle(Theme.secondaryText)
                .monospacedDigit()
        }
    }

    private func togglePreview() {
        guard let controller = PanelHost.controller else { return }
        if previewOn {
            controller.model.previewPinned = false
            controller.hide()
            previewOn = false
        } else {
            controller.model.previewPinned = true
            controller.show()
            previewOn = true
        }
    }

    /// 预览钉住状态必须随页面退出释放，不能让面板永远失去失焦隐藏。
    private func releasePreview() {
        guard previewOn else { return }
        previewOn = false
        PanelHost.controller?.model.previewPinned = false
        PanelHost.controller?.hide()
    }

    var body: some View {
        let langKey = appLanguage.resolved.rawValue
        Form {
            Picker(L10n.Settings.Position.label, selection: $settings.position) {
                ForEach(PanelPosition.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .id("picker-position-\(langKey)")
            TextField(L10n.Settings.placeholderLabel, text: $settings.placeholderText)
                .id("field-placeholder-\(langKey)")
            Toggle(L10n.Settings.hideOnBlur, isOn: $settings.hideOnBlur)
            Toggle(L10n.Settings.clipboardPrefill, isOn: $settings.prefillFromClipboard)
                .onChange(of: settings.prefillFromClipboard) { _, on in
                    if on { ClipboardWatch.shared.start() } else { ClipboardWatch.shared.stop() }
                }

            Section(L10n.Settings.Motion.section) {
                Slider(value: $settings.motionScale, in: Layout.Motion.minScale...Layout.Motion.maxScale) {
                    labeled(L10n.Settings.Motion.scale, settings.motionScale)
                }
                HStack(spacing: Layout.Spacing.m) {
                    Spacer(minLength: 0)
                    Button(previewOn ? L10n.Settings.previewStop : L10n.Settings.previewStart) { togglePreview() }
                    Button(L10n.Common.restoreDefault) { settings.resetAppearanceDefaults() }
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .onDisappear { releasePreview() }
    }
}

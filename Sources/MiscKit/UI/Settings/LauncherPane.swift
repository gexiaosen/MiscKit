import MiscKitCore
import SwiftUI

/// 启动器外观与行为；通用页不再混放面板细节。
struct LauncherPane: View {
    @Bindable var settings: AppSettings
    @Environment(\.appLanguage) private var appLanguage

    var body: some View {
        // 语言切换后整页要跟着重算：显式读一次当前语言建立依赖（见 GeneralPane 注释）。
        let _ = appLanguage
        Form {
            LabeledContent(L10n.Settings.Position.label) {
                MKDropdown(items: PanelPosition.allCases,
                           title: { $0.label },
                           selection: $settings.position,
                           label: L10n.Settings.Position.label)
                    .frame(width: Layout.ControlMetrics.menuIdealWidth)
            }
            // 不用 LabeledContent：它遇到 MKTextField（NSViewRepresentable）仍会切成
            // 「标签在上、输入框在下」的竖排，且标签顶对齐。手写一行 HStack 默认居中对齐，
            // 标签与输入框严格同一水平线；输入框定宽 200，右侧与下拉行对齐。
            HStack(spacing: Layout.Spacing.m) {
                Text(L10n.Settings.placeholderLabel)
                Spacer(minLength: 0)
                MKTextField(text: $settings.placeholderText,
                            label: L10n.Settings.placeholderLabel)
                    .frame(width: 200)
            }
            Toggle(L10n.Settings.hideOnBlur, isOn: $settings.hideOnBlur)
                .toggleStyle(.inkSwitch)
            Toggle(L10n.Settings.clipboardPrefill, isOn: $settings.prefillFromClipboard)
                .toggleStyle(.inkSwitch)
                .onChange(of: settings.prefillFromClipboard) { _, on in
                    if on { ClipboardWatch.shared.start() } else { ClipboardWatch.shared.stop() }
                }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}

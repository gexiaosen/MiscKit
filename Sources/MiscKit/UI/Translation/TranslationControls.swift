import MiscKitCore
import SwiftUI

/// 翻译页与翻译设置共用的小控件：统一墨色主按钮、文字动作与状态徽章，
/// 动效走全局减少动态效果出口。
enum TranslationMotion {
    @MainActor
    static func animation(_ base: TimeInterval) -> Animation? {
        let duration = AccessibilityPreferences.shared.motionDuration(base)
        return duration > 0 ? .easeOut(duration: duration) : nil
    }
}

/// 图标小按钮：交换语言等工具条动作，圆角与语言菜单标签一致。
struct TranslationIconButton: View {
    let symbol: String
    let label: String
    var enabled = true
    var size: CGFloat = 26
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(Type.label.weight(.semibold))
                .foregroundStyle(enabled ? Theme.textBody : Theme.decorationOnly)
                .frame(width: size, height: size)
                .background(hovering && enabled ? Theme.controlHoverFill : Color.clear,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .animation(TranslationMotion.animation(Layout.Motion.hoverFeedback), value: hovering)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// 设置页里的小状态徽章：下载中 / 已下载等，胶囊底与设置页标签同一套字阶。
struct TranslationStatusBadge: View {
    let text: String
    var tint: Color = Theme.textBody
    var fill: Color = Theme.chipFill

    var body: some View {
        Text(text)
            .font(Type.micro.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .frame(height: 17)
            .background(fill, in: Capsule())
            .lineLimit(1)
    }
}

import MiscKitCore
import SwiftUI

/// 翻译页与翻译设置共用的小控件：统一墨色主按钮、文字动作与状态徽章，
/// 动效走全局减少动态效果与倍率。
enum TranslationMotion {
    @MainActor
    static func animation(_ base: TimeInterval) -> Animation? {
        let duration = AccessibilityPreferences.shared.motionDuration(
            base, scale: AppSettings.shared.motionScale)
        return duration > 0 ? .easeOut(duration: duration) : nil
    }
}

/// 唯一的主按钮：墨色实底 + 反色字，圆角与设置页其它主按钮一致。
struct TranslationPrimaryButton: View {
    let title: String
    var symbol: String?
    var enabled = true
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(Type.micro.weight(.bold))
                }
                Text(title)
                    .font(Type.label.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(Theme.inkInverted)
            .padding(.horizontal, 14)
            .frame(height: 28)
            .background(Theme.ink.opacity(!enabled ? 0.35 : (hovering ? 0.86 : 1)),
                        in: RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius,
                                             style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius,
                                           style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .animation(TranslationMotion.animation(Layout.Motion.hoverFeedback), value: hovering)
    }
}

/// 轻量文字动作：默认无底，悬浮时浮出一层胶囊底；危险动作走错误色。
struct TranslationTextButton: View {
    let title: String
    var symbol: String?
    var destructive = false
    var enabled = true
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(Type.micro.weight(.semibold))
                }
                Text(title)
                    .font(Type.meta.weight(.medium))
                    .lineLimit(1)
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(background, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .animation(TranslationMotion.animation(Layout.Motion.hoverFeedback), value: hovering)
    }

    private var foreground: Color {
        guard enabled else { return Theme.decorationOnly }
        if destructive { return hovering ? Theme.errorText : Theme.secondaryText }
        return Theme.textBody
    }

    private var background: Color {
        guard enabled, hovering else { return .clear }
        return destructive ? Theme.errorFill : Theme.controlHoverFill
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

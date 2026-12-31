import MiscKitCore
import SwiftUI

/// 设置窗（以及翻译工作区）唯一的按钮家族：Primary / Secondary / Text。
///
/// - `primary`：28 高 · r8 · 墨底反色字；hover ink × 0.86，按下 ink × 0.80 且 0.98。
/// - `secondary`：28 高 · r8 · chipFill + 静息边；hover controlHoverFill。
/// - `text`：24 高 · 胶囊无底；hover controlHoverFill；危险动作 hover 转 errorText + errorFill。
/// - 图标按钮（`title` 为空）：24×24 键壳 r6。
///
/// 字级一律 `Type.label`（12）· medium，图标 inline 12；禁用统一 0.4 + decorationOnly。
struct MKButton: View {
    enum Kind {
        case primary, secondary, text
    }

    let title: String
    let symbol: String?
    let kind: Kind
    let destructive: Bool
    let isDefault: Bool
    let accessibilityText: String?
    let action: () -> Void

    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    init(title: String,
         symbol: String? = nil,
         kind: Kind = .secondary,
         destructive: Bool = false,
         isDefault: Bool = false,
         action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.kind = kind
        self.destructive = destructive
        self.isDefault = isDefault
        self.accessibilityText = nil
        self.action = action
    }

    /// 图标按钮（无文字）：label 只给 VoiceOver 与 tooltip。
    init(symbol: String,
         kind: Kind = .text,
         destructive: Bool = false,
         label: String,
         action: @escaping () -> Void) {
        self.title = ""
        self.symbol = symbol
        self.kind = kind
        self.destructive = destructive
        self.isDefault = false
        self.accessibilityText = label
        self.action = action
    }

    var body: some View {
        let iconOnly = title.isEmpty
        Button(action: action) {
            HStack(spacing: Layout.Spacing.xs) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(Type.label.weight(.medium))
                }
                if !iconOnly {
                    Text(title)
                        .font(Type.label.weight(.medium))
                        .lineLimit(1)
                }
            }
        }
        .buttonStyle(MKButtonStyle(kind: kind, destructive: destructive, enabled: enabled,
                                   hovering: hovering, iconOnly: iconOnly))
        .modifier(MKButtonDefaultAction(isDefault: isDefault && !iconOnly))
        .onHover { hovering = $0 }
        .accessibilityLabel(Text(accessibilityText ?? title))
        .modifier(MKButtonHelp(text: accessibilityText))
    }
}

private struct MKButtonDefaultAction: ViewModifier {
    let isDefault: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if isDefault {
            content.keyboardShortcut(.defaultAction)
        } else {
            content
        }
    }
}

private struct MKButtonHelp: ViewModifier {
    let text: String?

    @ViewBuilder
    func body(content: Content) -> some View {
        if let text, !text.isEmpty {
            content.help(text)
        } else {
            content
        }
    }
}

private struct MKButtonStyle: ButtonStyle {
    let kind: MKButton.Kind
    let destructive: Bool
    let enabled: Bool
    let hovering: Bool
    let iconOnly: Bool

    private var height: CGFloat {
        kind == .text ? Layout.Metric.controlSmHeight : Layout.Metric.controlMdHeight
    }

    private var horizontalPadding: CGFloat {
        switch kind {
        case .primary, .secondary: return Layout.Spacing.m
        case .text: return Layout.Spacing.s
        }
    }

    private var backgroundShape: AnyShape {
        if kind == .text, !iconOnly {
            return AnyShape(Capsule(style: .continuous))
        }
        let radius = kind == .text ? Layout.Metric.controlKeyCornerRadius : Layout.Metric.controlCornerRadius
        return AnyShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    private var foreground: Color {
        switch kind {
        case .primary:
            return enabled ? Theme.inkInverted : Theme.decorationOnly
        case .secondary:
            return enabled ? Theme.rowText : Theme.decorationOnly
        case .text:
            guard enabled else { return Theme.decorationOnly }
            if destructive, hovering { return Theme.errorText }
            return hovering ? Theme.rowText : Theme.textBody
        }
    }

    private func fill(pressed: Bool) -> Color {
        switch kind {
        case .primary:
            if pressed { return Theme.ink.opacity(0.80) }
            return hovering ? Theme.ink.opacity(0.86) : Theme.ink
        case .secondary:
            return (pressed || hovering) && enabled ? Theme.controlHoverFill : Theme.chipFill
        case .text:
            guard enabled, hovering else { return .clear }
            return destructive ? Theme.errorFill : Theme.controlHoverFill
        }
    }

    private var opacity: Double {
        if kind == .text { return 1 }
        return enabled ? 1 : 0.4
    }

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && enabled
        return configuration.label
            .foregroundStyle(foreground)
            .padding(.horizontal, iconOnly ? 0 : horizontalPadding)
            .frame(width: iconOnly ? Layout.Metric.controlSmHeight : nil, height: height)
            .background(fill(pressed: configuration.isPressed), in: backgroundShape)
            .overlay {
                if kind == .secondary {
                    RoundedRectangle(cornerRadius: Layout.Metric.controlCornerRadius, style: .continuous)
                        .strokeBorder(Theme.borderSubtle, lineWidth: 0.5)
                }
            }
            .contentShape(backgroundShape)
            .opacity(opacity)
            .scaleEffect(pressed ? 0.98 : 1)
            .animation(SettingsControlMotion.animation(Layout.Motion.hoverFeedback), value: configuration.isPressed)
            .animation(SettingsControlMotion.animation(Layout.Motion.hoverFeedback), value: hovering)
    }
}

import AppKit
import MiscKitCore
import SwiftUI

/// 移除安全区边距，确保内容贴合窗口边框。
/// 尺寸由 AppKit 窗口管理，不让 SwiftUI 的内容最小高度反推窗口大小——
/// 否则切进功能详情（Form）时，窗口会被内容撑高。
final class FullBleedHostingView<Content: View>: NSHostingView<Content> {
    override var safeAreaInsets: NSEdgeInsets { NSEdgeInsets() }

    required init(rootView: Content) {
        super.init(rootView: rootView)
        sizingOptions = []
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

/// 行左侧方块：始终显示功能自己的 SF Symbol。
/// 快捷键序号不再占用方块（`digit` 仍供 ⌘N 提示与无障碍文案使用）。
struct ResultTile: View {
    let symbol: String
    let index: Int
    /// 工具自己的底色。nil 表示不上色（入口行等），保持中性方块。
    var tint: Color?
    /// 选中态由 `RowSelection` 统一决定：方块反白实心，不靠整行铺灰底
    var selected = false

    var body: some View {
        RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius, style: .continuous)
            .fill(selected ? RowSelection.tileFill(selected: true) : (tint ?? Theme.tileFill))
            .frame(width: Layout.Metric.tile, height: Layout.Metric.tile)
            .overlay {
                Image(systemName: symbol)
                    .font(Type.body)
                    .foregroundStyle(symbolStyle)
                    .symbolRenderingMode(.monochrome)
            }
    }

    /// 选中的方块是墨底，符号反色；有底色的方块压白；中性方块用次级灰。
    private var symbolStyle: Color {
        if selected { return RowSelection.tileText(selected: true) }
        return tint == nil ? Theme.secondaryText : Theme.onTint
    }

    static func digit(for index: Int) -> String? {
        switch index {
        case 0..<9: return "\(index + 1)"
        case 9: return "0"
        default: return nil
        }
    }
}

struct ResultRow: View {
    let result: ToolResult
    let isSelected: Bool
    let index: Int
    /// 列表层共享的 OTP 时钟；非 OTP 结果不读它。
    var otpDate: Date? = nil
    @Environment(\.showsShortcutHints) private var showsShortcutHints
    @Environment(\.appLanguage) private var appLanguage
    @State private var settings = AppSettings.shared
    @State private var a11y = AccessibilityPreferences.shared
    @State private var hovering = false
    let action: () -> Void

    var body: some View {
        let _ = appLanguage
        Button(action: action) {
            HStack(spacing: Layout.Spacing.m) {
                if let iconURL = result.iconURL {
                    AppIconView(url: iconURL)
                        .overlay(alignment: .bottomTrailing) {
                            if result.isRunning {
                                Circle()
                                    .fill(Theme.runningDot)
                                    .frame(width: 7, height: 7)
                                    .overlay(Circle().strokeBorder(Theme.hairline, lineWidth: 0.5))
                                    .accessibilityHidden(true)
                            }
                        }
                } else {
                    ResultTile(symbol: result.symbol, index: index,
                               tint: Theme.toolTint(result.toolID),
                               selected: isSelected)
                }
                VStack(alignment: .leading, spacing: 2) {
                    highlightedTitle
                        .font(Type.row.weight(RowSelection.titleWeight(selected: isSelected)))
                        .lineLimit(1)
                    if !result.subtitle.isEmpty {
                        Text(result.subtitle)
                            .font(Type.label)
                            .foregroundStyle(Theme.textBody)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    if let detail = result.detail, !detail.isEmpty {
                        Text(detail)
                            .font(Type.label)
                            .foregroundStyle(Theme.textBody)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 2)
                    }
                }
                Spacer(minLength: Layout.Spacing.s)
                trailingAccessory
                    .animation(keycapAnimation, value: showsShortcutHints)
            }
            .padding(.horizontal, Layout.SpacingValue.rowPadding)
            .padding(.vertical, result.detail == nil ? 0 : Layout.Spacing.s)
            .frame(minHeight: Layout.Metric.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(rowBackground,
                    in: RoundedRectangle(cornerRadius: Layout.Metric.rowCornerRadius, style: .continuous))
        // 选中态：使用半透明玻璃高亮与方块反白，保持整体通透度。
        .modifier(SelectedRowGlass(selected: isSelected))
        .modifier(RowShortcutModifier(index: index))
        // 鼠标悬浮只做“这一行可点”的轻提示；键盘选中态仍走上面的玻璃，不抢焦点。
        .animation(hoverAnimation, value: hovering)
        .onHover { inside in
            hovering = inside
            if inside { NSCursor.pointingHand.set() } else { NSCursor.arrow.set() }
        }
        // VoiceOver：整行一条元素。默认合并会把序号方块、来源标签、⌘N 胶囊
        // 全念一遍，用户要在噪声里找真正的信息；这里显式给一条干净的。
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityHint(L10n.Launcher.A11y.hint)
        .accessibilityAddTraits(.isButton)
    }

    /// ⌘ 数字提示的出现动画：按住 ⌘ 弹出来，松开瞬收。
    private var keycapAnimation: Animation? {
        let duration = a11y.motionDuration(Layout.Motion.shortcutHint, scale: settings.motionScale)
        return duration > 0 ? .easeOut(duration: duration) : nil
    }

    /// 悬浮底只给未选中行；选中行已经有玻璃层，再叠一层会显脏。
    private var rowBackground: Color {
        isSelected || !hovering ? .clear : Theme.controlHoverFill
    }

    private var hoverAnimation: Animation? {
        let duration = a11y.motionDuration(Layout.Motion.hoverFeedback, scale: settings.motionScale)
        return duration > 0 ? .easeOut(duration: duration) : nil
    }

    /// 标题 + 副标题 + 命中的快捷键，顺序与视觉一致。
    private var accessibilityText: String {
        var parts: [String] = [result.title]
        if !result.subtitle.isEmpty { parts.append(result.subtitle) }
        if result.isRunning { parts.append(L10n.Launcher.A11y.running) }
        if let detail = result.detail, !detail.isEmpty { parts.append(detail) }
        if let trailingText = result.trailingText, !trailingText.isEmpty { parts.append(trailingText) }
        if case .copyOTP = result.action {
            parts.append(L10n.Launcher.A11y.copyOTP)
        } else if !result.source.isEmpty {
            parts.append(L10n.Launcher.A11y.source(result.source))
        }
        if let digit = ResultTile.digit(for: index) { parts.append(L10n.Launcher.A11y.shortcut(digit)) }
        if isSelected { parts.append(L10n.Launcher.A11y.selected) }
        return parts.joined(separator: L10n.Launcher.A11y.separator)
    }

    /// 有应用图标时，左侧让位给图标；快捷键提示移到右侧，平时不显示数字，
    /// 按住 ⌘ 才亮起（由启动器注入环境值）。OTP 账户行优先显示实时验证码。
    @ViewBuilder
    private var trailingAccessory: some View {
        if let trailingText = result.trailingText, !trailingText.isEmpty {
            Text(trailingText)
                .font(Type.row.weight(.semibold).monospacedDigit())
                .foregroundStyle(Theme.ink)
                .lineLimit(1)
        } else if case .copyOTP(let accountID) = result.action,
           let account = OTPStore.shared.accounts.first(where: { $0.id == accountID }) {
            OTPCodeBadge(account: account, date: otpDate)
        } else if result.iconURL != nil {
            if showsShortcutHints {
                keycap.transition(.scale(scale: 0.9).combined(with: .opacity))
            }
        } else if !result.source.isEmpty {
            Text(result.source)
                .font(Type.label)
                .foregroundStyle(Theme.textBody)
                .lineLimit(1)
                .transition(.opacity)
        }
    }

    @ViewBuilder
    private var keycap: some View {
        if let digit = ResultTile.digit(for: index) {
            Text("⌘\(digit)")
                .font(Type.rounded(.meta).weight(.medium).monospacedDigit())
                .foregroundStyle(Theme.keycapText.opacity(0.8))
                .padding(.horizontal, 6)
                .frame(height: 18)
                .background(Theme.keycapFill.opacity(0.6),
                            in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        }
    }

    /// 命中片段：墨色 + 加粗 + 下划线，不再上蓝色。
    /// 玻璃上的一块饱和色会把周围副标题压灰，墨色加一条线反而更"是这行被命中了"。
    private var highlightedTitle: Text {
        let title = result.title
        guard let fragment = result.highlight, !fragment.isEmpty,
              let range = title.range(of: fragment, options: .caseInsensitive) else {
            return Text(title)
        }
        let head = Text(String(title[..<range.lowerBound]))
        let hit = Text(String(title[range]))
            .foregroundStyle(Theme.ink)
            .fontWeight(.semibold)
            .underline(true, color: Theme.ink.opacity(0.45))
        let tail = Text(String(title[range.upperBound...]))
        return Text("\(head)\(hit)\(tail)")
    }
}

/// 启动器结果里的实时 OTP 码；执行时才真正出码，这里只负责显示。
/// 时间由结果列表统一传入，不能在这里另起 `TimelineView`：那会让每行按出现时刻错开刷新相位。
private struct OTPCodeBadge: View {
    let account: OTPAccount
    let date: Date?
    @Environment(\.appLanguage) private var appLanguage

    var body: some View {
        let _ = appLanguage
        let code = date.flatMap { OTPStore.shared.code(for: account, date: $0) }
        HStack(spacing: 5) {
            Text(code ?? "—")
                .font(Type.row.weight(.semibold).monospacedDigit())
                .foregroundStyle(code == nil ? Theme.decorationOnly : Theme.rowText)
            if let date,
               let remaining = OTPStore.shared.secondsRemaining(for: account, date: date) {
                Text("\(remaining)s")
                    .font(Type.label.monospacedDigit())
                    .foregroundStyle(Theme.textBody)
            }
        }
        .accessibilityLabel(L10n.Launcher.A11y.currentOTP)
    }
}

private struct ShowsShortcutHintsKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// 平时藏起 ⌘1…⌘9 数字，按住 ⌘ 才显示；快捷键本身始终有效。
    var showsShortcutHints: Bool {
        get { self[ShowsShortcutHintsKey.self] }
        set { self[ShowsShortcutHintsKey.self] = newValue }
    }
}

/// ⌘1…⌘9、第 10 行 ⌘0。
struct RowShortcutModifier: ViewModifier {
    let index: Int

    func body(content: Content) -> some View {
        if let digit = ResultTile.digit(for: index) {
            content.keyboardShortcut(KeyEquivalent(Character(digit)), modifiers: .command)
        } else {
            content
        }
    }
}

/// 只有选中那一行才有玻璃层。⚠ 视图树会因此多/少一层，选中项移动时是"跳"而不是形变；
/// 要形变得把整列包进 `GlassEffectContainer` 并给每行 `glassEffectID`，那是另一件事。
struct SelectedRowGlass: ViewModifier {
    let selected: Bool
    /// 各列表的行圆角不一样（稿纸 8、hosts 段 10、hosts 行 6），玻璃层要跟自己那张卡同心
    var cornerRadius: CGFloat = Layout.Metric.rowCornerRadius

    func body(content: Content) -> some View {
        if selected {
            if #available(macOS 26.0, *) {
                content.glassEffect(RowSelection.glass.swiftUI, in: shape)
            } else {
                // 14/15 没有 Liquid Glass：用系统材质做同样的"浮起一层"。
                content.background(.ultraThinMaterial, in: shape)
            }
        } else {
            content
        }
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }
}

/// 结果行级联浮入。`delay` 在行出现的那一刻才求值：列表首次展开的一小段时间内
/// 逐行递延，之后的输入与滚动回收都直接出现，不会每敲一个字重演一遍。
/// 时长由调用方按 `motionScale` 与"减少动态效果"算好，这里不碰任何时间字面量。
struct RowReveal: ViewModifier {
    let delay: () -> TimeInterval?
    let duration: TimeInterval
    let offset: CGFloat

    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : offset)
            .onAppear {
                guard duration > 0, let delay = delay() else { shown = true; return }
                withAnimation(.easeOut(duration: duration).delay(delay)) { shown = true }
            }
    }
}

/// 面板里共用的轻提示：成功/失败态小胶囊。
/// 只负责长相，进出场由调用方给出事务；这样 hosts、计算器、更新等场景不会各写一套。
struct ToastBanner: View {
    enum Tone {
        case success
        case error
    }

    let text: String
    var tone: Tone = .success
    var showsIcon = true

    var body: some View {
        HStack(spacing: 4) {
            if showsIcon {
                Group {
                    if #available(macOS 26.0, *) {
                        Image(systemName: "checkmark")
                            .font(Type.micro.weight(.bold))
                            .symbolEffect(.drawOn, options: .nonRepeating)
                    } else {
                        // 14/15 没有 drawOn：用脉冲承担同一个“刚刚生效”的提示。
                        Image(systemName: "checkmark")
                            .font(Type.micro.weight(.bold))
                            .symbolEffect(.pulse, options: .nonRepeating)
                    }
                }
            }
            Text(text)
                .font(Type.label.weight(.medium))
        }
        .foregroundStyle(tone == .success ? Theme.successText : Theme.errorText)
        .padding(.horizontal, 12)
        .frame(height: 26)
        .background(tone == .success ? Theme.successFill : Theme.errorFill, in: Capsule())
    }
}

/// 面板内的小胶囊片：分段选择、开关、筛选共用。
/// 选中 = 墨底反色（不再出现系统蓝），未选中透明，悬浮时只给一层极淡底。
struct ChipSegment: View {
    let title: String
    let isOn: Bool
    var action: () -> Void

    @State private var settings = AppSettings.shared
    @State private var a11y = AccessibilityPreferences.shared
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Type.label.weight(isOn ? .semibold : .regular))
                .foregroundStyle(isOn ? Theme.inkInverted : Theme.textBody)
                .padding(.horizontal, 9)
                .frame(height: 24)
                .background {
                    Capsule().fill(isOn ? Theme.ink
                                   : (hovering ? Theme.controlHoverFill : Color.clear))
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(feedback, value: hovering)
        .animation(feedback, value: isOn)
    }

    private var feedback: Animation? {
        let duration = a11y.motionDuration(Layout.Motion.hoverFeedback, scale: settings.motionScale)
        return duration > 0 ? .easeOut(duration: duration) : nil
    }
}

/// 一组互斥的胶囊片。间距 2，读到的是一个整体而不是一排按钮。
struct ChipGroup<Item: Hashable>: View {
    let items: [Item]
    let title: (Item) -> String
    let isOn: (Item) -> Bool
    let action: (Item) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.self) { item in
                ChipSegment(title: title(item), isOn: isOn(item)) { action(item) }
            }
        }
    }
}

/// 工具条上的文字按钮：没有描边、没有默认 bezel，只有悬浮时的一层胶囊底。
struct PanelTextButton: View {
    let title: String
    var enabled = true
    var action: () -> Void

    @State private var settings = AppSettings.shared
    @State private var a11y = AccessibilityPreferences.shared
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Type.label.weight(.medium))
                .foregroundStyle(enabled ? Theme.textBody : Theme.decorationOnly)
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(hovering && enabled ? Theme.controlHoverFill : Color.clear,
                            in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .animation(feedback, value: hovering)
    }

    private var feedback: Animation? {
        let duration = a11y.motionDuration(Layout.Motion.hoverFeedback, scale: settings.motionScale)
        return duration > 0 ? .easeOut(duration: duration) : nil
    }
}

/// 跨行滑动的选中高亮：浅灰底 + 0.5pt 描边整块跟着选中项走。
/// 底色放进滑动层里，才不会出现"描边在飞、色块瞬移"的割裂；玻璃只准面板底衬与列表选中行两处，
/// 这里刻意不用玻璃。
struct SlidingRowHighlight: View {
    let namespace: Namespace.ID
    var cornerRadius: CGFloat = Layout.Metric.rowCornerRadius

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Theme.sidebarSelectedFill)
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(RowSelection.border(selected: true), lineWidth: 0.5)
            }
            .matchedGeometryEffect(id: "sliding-row-highlight", in: namespace)
    }
}

/// 验收探针：把玻璃外框**实际被排版到的尺寸**打出来。
/// 窗口 frame 对不等于玻璃铺满了——标题栏的顶部安全区会把 SwiftUI 内容整块往下顶，
/// 于是顶上多出一条透明带，红绿灯落在玻璃外面。这条日志就是用来分辨这两件事的。
struct ChromeProbe: View {
    var body: some View {
        GeometryReader { geo in
            // onAppear 量到的是排版前的建议尺寸，会骗人；这里等排版完再读 GeometryReader 的实际尺寸。
            Color.clear
                .onAppear { log(geo.size) }
                .onChange(of: geo.size) { _, size in log(size) }
        }
    }

    private func log(_ size: CGSize) {
        #if DEBUG
        if ProcessInfo.processInfo.environment["MISCKIT_DEBUG"] != nil {
            NSLog("[settings] chrome=%.0fx%.0f", size.width, size.height)
        }
        #endif
    }
}

/// 设置窗的底衬：一整块**单层** Liquid Glass，不上色。
///
/// 刻意写在这个文件里 —— `ContrastAuditTests` 只允许 `Components.swift` 与
/// `LauncherView.swift` 出现 `.glassEffect(`，所以玻璃不可能在第三个文件里悄悄长出来。
/// 窗口本身必须是非不透明的（见 `AppDelegate.openSettings`），否则玻璃没有桌面可透。
struct ChromeGlass: ViewModifier {
    var cornerRadius: CGFloat = SettingsChrome.radius

    @Environment(\.colorScheme) private var scheme

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    func body(content: Content) -> some View {
        content.background {
            // 底衬在下、玻璃在上，两层都只做背景：内容不被玻璃包住，
            // 文字与控件就不走玻璃合成通道（vibrancy 会把标签冲成灰）。
            ZStack {
                shape.fill(Theme.chromeBacking(for: scheme))
                if #available(macOS 26.0, *) {
                    Color.clear.glassEffect(Theme.panelGlass.swiftUI, in: shape)
                } else {
                    // 14/15 没有 Liquid Glass：用系统材质兜底，边与投影保持不变。
                    shape.fill(.ultraThinMaterial)
                }
            }
        }
        // 玻璃自己给的边在浅色桌面上会消失，所以补一条 hairline。
        // 投影交给窗口服务器（NSWindow.hasShadow）：在视图上再画一层 shadow 会被
        // 窗口矩形裁掉，四个角只剩一截突出的圆弧，看着像叠了两层圆角。
        .overlay(shape.strokeBorder(Theme.hairline, lineWidth: 0.5))
    }
}

extension View {
    func chromeGlass(cornerRadius: CGFloat = SettingsChrome.radius) -> some View {
        modifier(ChromeGlass(cornerRadius: cornerRadius))
    }
}

/// 弹出面板（popover）自己的玻璃：直接作用在面板内容上，和启动器面板同一种做法，
/// 不垫任何底衬颜色；配合 `.presentationBackground(.clear)` 才能让玻璃透出背后的设置页。
/// 26 以上用 `.regular`，14/15 回退系统材质；留在本文件继续受对比度门禁约束。
private struct PopoverGlassSurface: ViewModifier {
    var cornerRadius: CGFloat = 14

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content
                .glassEffect(Theme.panelGlass.swiftUI, in: shape)
                .overlay(shape.strokeBorder(Theme.hairline, lineWidth: 0.5))
                .clipShape(shape)
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.strokeBorder(Theme.hairline, lineWidth: 0.5))
                .clipShape(shape)
        }
    }
}

extension View {
    func popoverGlass(cornerRadius: CGFloat = 14) -> some View {
        modifier(PopoverGlassSurface(cornerRadius: cornerRadius))
    }
}

import AppKit
import MiscKitCore
import SwiftUI

// MARK: - 动效出口

/// 所有 GitHub 工作区动效的统一出口：必须经过减少动态效果与全局动效倍率，
/// 视图里不再自己写动画时长。
@MainActor
enum GitHubMotion {
    static func animation(_ base: TimeInterval) -> Animation? {
        let duration = AccessibilityPreferences.shared.motionDuration(
            base, scale: AppSettings.shared.motionScale)
        return duration > 0 ? .easeOut(duration: duration) : nil
    }
}

// MARK: - 受控标签外观

enum GitHubTagAppearance {
    struct ColorOption: Identifiable {
        let id: String
        let title: String
        let color: Color?
    }

    struct SymbolOption: Identifiable {
        let id: String
        let symbol: String
        let title: String
    }

    static let colorIDs = ["graphite", "blue", "indigo", "teal", "cyan", "green", "amber", "violet", "pink"]

    static var colorOptions: [ColorOption] {
        [
            ColorOption(id: "", title: L10n.GitHubStars.tagsColorDefault, color: nil),
            ColorOption(id: "graphite", title: L10n.GitHubStars.tagsColorGraphite, color: Theme.Palette.graphite),
            ColorOption(id: "blue", title: L10n.GitHubStars.tagsColorBlue, color: Theme.Palette.blue),
            ColorOption(id: "indigo", title: L10n.GitHubStars.tagsColorIndigo, color: Theme.Palette.indigo),
            ColorOption(id: "teal", title: L10n.GitHubStars.tagsColorTeal, color: Theme.Palette.teal),
            ColorOption(id: "cyan", title: L10n.GitHubStars.tagsColorCyan, color: Theme.Palette.cyan),
            ColorOption(id: "green", title: L10n.GitHubStars.tagsColorGreen, color: Theme.Palette.green),
            ColorOption(id: "amber", title: L10n.GitHubStars.tagsColorAmber, color: Theme.Palette.amber),
            ColorOption(id: "violet", title: L10n.GitHubStars.tagsColorViolet, color: Theme.Palette.violet),
            ColorOption(id: "pink", title: L10n.GitHubStars.tagsColorPink, color: Theme.Palette.pink),
        ]
    }

    static var symbolOptions: [SymbolOption] {
        [
            SymbolOption(id: "star", symbol: "star", title: L10n.GitHubStars.tagsSymbolStar),
            SymbolOption(id: "bookmark", symbol: "bookmark", title: L10n.GitHubStars.tagsSymbolBookmark),
            SymbolOption(id: "tag", symbol: "tag", title: L10n.GitHubStars.tagsSymbolTag),
            SymbolOption(id: "folder", symbol: "folder", title: L10n.GitHubStars.tagsSymbolFolder),
            SymbolOption(id: "bolt", symbol: "bolt", title: L10n.GitHubStars.tagsSymbolBolt),
            SymbolOption(id: "flag", symbol: "flag", title: L10n.GitHubStars.tagsSymbolFlag),
            SymbolOption(id: "heart", symbol: "heart", title: L10n.GitHubStars.tagsSymbolHeart),
            SymbolOption(id: "book", symbol: "book", title: L10n.GitHubStars.tagsSymbolBook),
            SymbolOption(id: "wrench", symbol: "wrench.and.screwdriver", title: L10n.GitHubStars.tagsSymbolWrench),
            SymbolOption(id: "terminal", symbol: "terminal", title: L10n.GitHubStars.tagsSymbolTerminal),
            SymbolOption(id: "cloud", symbol: "cloud", title: L10n.GitHubStars.tagsSymbolCloud),
            SymbolOption(id: "box", symbol: "shippingbox", title: L10n.GitHubStars.tagsSymbolBox),
            SymbolOption(id: "sparkles", symbol: "sparkles", title: L10n.GitHubStars.tagsSymbolSparkles),
            SymbolOption(id: "cube", symbol: "cube", title: L10n.GitHubStars.tagsSymbolCube),
            SymbolOption(id: "tray", symbol: "tray", title: L10n.GitHubStars.tagsSymbolTray),
        ]
    }

    static func color(for id: String?) -> Color? {
        guard let id, !id.isEmpty else { return nil }
        return colorOptions.first { $0.id == id }?.color
    }

    static func symbolName(for id: String?) -> String? {
        guard let id, !id.isEmpty else { return nil }
        return symbolOptions.first { $0.id == id }?.symbol
    }
}

enum GitHubPlatform {
    static func title(_ platform: GitHubReleasePlatform) -> String {
        switch platform {
        case .mac: return L10n.GitHubStars.platformMac
        case .windows: return L10n.GitHubStars.platformWindows
        case .linux: return L10n.GitHubStars.platformLinux
        case .ios: return L10n.GitHubStars.platformIOS
        case .android: return L10n.GitHubStars.platformAndroid
        case .docker: return L10n.GitHubStars.platformDocker
        case .web: return L10n.GitHubStars.platformWeb
        case .cli: return L10n.GitHubStars.platformCLI
        case .other: return L10n.GitHubStars.platformOther
        }
    }

    static func title(for raw: String) -> String {
        if let platform = GitHubReleasePlatform(rawValue: raw.lowercased()) {
            return title(platform)
        }
        return raw
    }

    static func symbol(_ platform: GitHubReleasePlatform) -> String {
        switch platform {
        case .mac: return "laptopcomputer"
        case .windows: return "desktopcomputer"
        case .linux: return "terminal"
        case .ios: return "iphone"
        case .android: return "phone"
        case .docker: return "shippingbox"
        case .web: return "globe"
        case .cli: return "chevron.left.forwardslash.chevron.right"
        case .other: return "ellipsis.circle"
        }
    }
}

// MARK: - 时间、数字与文案

enum GitHubFormat {
    static func date(_ date: Date, locale: Locale, withTime: Bool = false) -> String {
        let style: Date.FormatStyle = withTime
            ? Date.FormatStyle(date: .abbreviated, time: .shortened)
            : Date.FormatStyle(date: .abbreviated, time: .omitted)
        return date.formatted(style.locale(locale))
    }

    static func compactCount(_ value: Int, locale: Locale) -> String {
        value.formatted(.number.notation(.compactName).locale(locale))
    }

    static func byteCount(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    static func sortTitle(_ sort: GitHubStarsSortOrder) -> String {
        switch sort {
        case .starredAt: return L10n.GitHubStars.sortStarred
        case .stars: return L10n.GitHubStars.sortStars
        case .updated: return L10n.GitHubStars.sortUpdated
        case .pushed: return L10n.GitHubStars.sortPushed
        case .name: return L10n.GitHubStars.sortName
        }
    }

    static func syncModeTitle(_ mode: GitHubStarsSyncMode) -> String {
        switch mode {
        case .smart: return L10n.GitHubStars.syncModeSmart
        case .incremental: return L10n.GitHubStars.syncModeIncremental
        case .full: return L10n.GitHubStars.syncModeFull
        }
    }
}

// MARK: - 外链安全

enum GitHubLinks {
    static func openGitHub(_ raw: String) -> Bool {
        guard let url = URL(string: raw), url.scheme == "https",
              url.host?.lowercased() == "github.com" else {
            return false
        }
        return NSWorkspace.shared.open(url)
    }

    static func openReleaseURL(_ raw: String) -> Bool {
        guard let url = URL(string: raw), url.scheme == "https",
              let host = url.host?.lowercased(),
              host == "github.com" || host == "objects.githubusercontent.com"
                || host == "github-releases.githubusercontent.com"
                || host.hasSuffix(".githubusercontent.com") else {
            return false
        }
        return NSWorkspace.shared.open(url)
    }

    static func openWeb(_ raw: String) -> Bool {
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            return false
        }
        return NSWorkspace.shared.open(url)
    }

    static func isSafeMarkdownURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        return scheme == "https" || scheme == "http"
    }
}

// MARK: - 表面

private struct GitHubSurfaceModifier: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content
            .background(Theme.contentWell(for: scheme),
                        in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Theme.hairline, lineWidth: 0.5)
            }
    }
}

extension View {
    /// 内容区表面：全局 Glass 上的一层极淡底衬 + 一条 hairline，不叠加第二层材质。
    func gitHubSurface(cornerRadius: CGFloat = Layout.Metric.innerCornerRadius) -> some View {
        modifier(GitHubSurfaceModifier(cornerRadius: cornerRadius))
    }
}

// MARK: - 按钮与控件

struct GitHubPrimaryButton: View {
    let title: String
    var enabled = true
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Type.label.weight(.semibold))
                .foregroundStyle(Theme.inkInverted)
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(height: 28)
                .background(Theme.ink.opacity(!enabled ? 0.35 : (hovering ? 0.86 : 1)),
                            in: RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .animation(GitHubMotion.animation(Layout.Motion.hoverFeedback), value: hovering)
    }
}

/// 工具栏按钮：搜索旁的筛选、排序都用同一档圆角与高度，避免胶囊和方角混用。
struct GitHubToolbarButton: View {
    let title: String
    var symbol: String?
    var isOn = false
    var enabled = true
    var showsChevron = false
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            GitHubToolbarLabel(title: title, symbol: symbol, isOn: isOn,
                               enabled: enabled, showsChevron: showsChevron,
                               hovering: hovering)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .animation(GitHubMotion.animation(Layout.Motion.hoverFeedback), value: hovering)
        .animation(GitHubMotion.animation(Layout.Motion.hoverFeedback), value: isOn)
    }
}

struct GitHubToolbarLabel: View {
    let title: String
    var symbol: String?
    var isOn = false
    var enabled = true
    var showsChevron = false
    var hovering = false

    var body: some View {
        HStack(spacing: 5) {
            if let symbol {
                Image(systemName: symbol)
                    .font(Type.meta.weight(.semibold))
            }
            Text(title)
                .font(Type.label.weight(isOn ? .semibold : .regular))
                .lineLimit(1)
            if showsChevron {
                Image(systemName: "chevron.down")
                    .font(Type.micro.weight(.semibold))
            }
        }
        .foregroundStyle(isOn ? Theme.ink : (enabled ? Theme.textBody : Theme.decorationOnly))
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(background, in: RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius, style: .continuous)
                .strokeBorder(isOn ? Theme.ink.opacity(0.28) : Theme.hairline.opacity(0.65), lineWidth: 0.5)
        }
        .contentShape(RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius, style: .continuous))
        .opacity(enabled ? 1 : 0.5)
    }

    private var background: Color {
        if isOn { return Theme.multiSelectionFill }
        return hovering && enabled ? Theme.controlHoverFill : Theme.chipFill
    }
}

struct GitHubPillButton: View {
    let title: String
    var symbol: String?
    var isOn = false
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
                    .font(Type.label.weight(isOn ? .semibold : .regular))
                    .lineLimit(1)
            }
            .foregroundStyle(isOn ? Theme.inkInverted : Theme.textBody)
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(background, in: Capsule())
            .contentShape(Capsule())
            .opacity(enabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .animation(GitHubMotion.animation(Layout.Motion.hoverFeedback), value: hovering)
        .animation(GitHubMotion.animation(Layout.Motion.hoverFeedback), value: isOn)
    }

    private var background: Color {
        if isOn { return Theme.ink }
        return hovering && enabled ? Theme.controlHoverFill : Theme.chipFill
    }
}

struct GitHubIconButton: View {
    let symbol: String
    let label: String
    var isOn = false
    var enabled = true
    var size: CGFloat = 28
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(Type.label)
                .foregroundStyle(isOn ? Theme.inkInverted : Theme.textBody)
                .frame(width: size, height: size)
                .background(background,
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .opacity(enabled ? 1 : 0.35)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .animation(GitHubMotion.animation(Layout.Motion.hoverFeedback), value: hovering)
        .animation(GitHubMotion.animation(Layout.Motion.hoverFeedback), value: isOn)
        .help(label)
        .accessibilityLabel(label)
    }

    private var background: Color {
        if isOn { return Theme.ink }
        return hovering && enabled ? Theme.controlHoverFill : Color.clear
    }
}

struct GitHubTagChipView: View {
    let title: String
    var colorID: String?
    var symbolID: String?
    var isOn = false
    var removable = false
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                if let symbol = GitHubTagAppearance.symbolName(for: symbolID) {
                    Image(systemName: symbol)
                        .font(Type.micro.weight(.semibold))
                } else if let color = GitHubTagAppearance.color(for: colorID), !isOn {
                    Circle()
                        .fill(color)
                        .frame(width: 6, height: 6)
                }
                Text(title)
                    .font(Type.label.weight(isOn ? .semibold : .regular))
                    .lineLimit(1)
                if isOn {
                    Image(systemName: removable ? "xmark" : "checkmark")
                        .font(Type.micro.weight(.bold))
                }
            }
            .foregroundStyle(isOn ? Theme.inkInverted : Theme.textBody)
            .padding(.horizontal, Layout.Spacing.s)
            .frame(height: 22)
            .background(isOn ? Theme.ink : (hovering ? Theme.controlHoverFill : Theme.chipFill),
                        in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(GitHubMotion.animation(Layout.Motion.hoverFeedback), value: hovering)
    }
}

struct GitHubBadge: View {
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

struct GitHubSegmentedControl<Item: Hashable>: View {
    let items: [Item]
    let title: (Item) -> String
    @Binding var selection: Item
    var expands = false

    @Namespace private var namespace

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.self) { item in
                segment(item)
            }
        }
        .padding(Layout.Metric.segmentedTrackInset)
        .background(Theme.chipFill,
                    in: RoundedRectangle(cornerRadius: Layout.Metric.segmentedTrackCornerRadius,
                                         style: .continuous))
    }

    private func segment(_ item: Item) -> some View {
        let on = selection == item
        return Button {
            guard selection != item else { return }
            withAnimation(GitHubMotion.animation(Layout.Motion.tabSwitch)) {
                selection = item
            }
        } label: {
            Text(title(item))
                .font(Type.label.weight(on ? .semibold : .regular))
                .foregroundStyle(on ? Theme.inkInverted : Theme.textBody)
                .lineLimit(1)
                .frame(maxWidth: expands ? .infinity : nil)
                .padding(.horizontal, expands ? 4 : 10)
                .frame(height: Layout.Metric.segmentedItemHeight)
                .background {
                    if on {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Theme.ink)
                            .matchedGeometryEffect(id: "segment", in: namespace)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

struct GitHubNumberStepper: View {
    @Binding var value: Int
    let range: ClosedRange<Int>
    let display: (Int) -> String

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 1) {
            GitHubStepperIconButton(symbol: "minus", enabled: value > range.lowerBound) {
                value = max(value - 1, range.lowerBound)
            }
            Text(display(value))
                .font(Type.label.monospacedDigit())
                .foregroundStyle(Theme.rowText)
                .frame(minWidth: 54)
                .multilineTextAlignment(.center)
            GitHubStepperIconButton(symbol: "plus", enabled: value < range.upperBound) {
                value = min(value + 1, range.upperBound)
            }
        }
        .padding(2)
        .background(Theme.editWell(for: scheme),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct GitHubStepperIconButton: View {
    let symbol: String
    let enabled: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(Type.meta.weight(.semibold))
                .foregroundStyle(enabled ? Theme.textBody : Theme.decorationOnly)
                .frame(width: 24, height: 24)
                .background(hovering && enabled ? Theme.controlHoverFill : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .animation(GitHubMotion.animation(Layout.Motion.hoverFeedback), value: hovering)
    }
}

// MARK: - 分组与行

struct GitHubSectionCard<Content: View>: View {
    let title: String
    var symbol: String?
    @Environment(\.colorScheme) private var scheme
    @ViewBuilder let content: Content

    init(_ title: String, symbol: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.symbol = symbol
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.Spacing.s) {
            HStack(spacing: 5) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(Type.meta.weight(.semibold))
                        .foregroundStyle(Theme.textBody)
                }
                Text(title)
                    .font(Type.label.weight(.semibold))
                    .foregroundStyle(Theme.rowText)
            }
            content
        }
        .padding(Layout.Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.contentWell(for: scheme),
                    in: RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 0.5)
        }
    }
}

struct GitHubSettingRow<Trailing: View>: View {
    let title: String
    var hint: String?
    @ViewBuilder let trailing: Trailing

    init(_ title: String, hint: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.hint = hint
        self.trailing = trailing()
    }

    var body: some View {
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
            trailing
        }
        .frame(minHeight: 28)
    }
}

struct GitHubSearchField: View {
    let placeholder: String
    @Binding var text: String
    var focus: FocusState<Bool>.Binding?

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(Type.meta)
                .foregroundStyle(Theme.decorationOnly)
            Group {
                if let focus {
                    TextField("", text: $text,
                              prompt: Text(placeholder).foregroundStyle(Theme.searchHint))
                        .textFieldStyle(.plain)
                        .font(Type.label)
                        .focused(focus)
                } else {
                    TextField("", text: $text,
                              prompt: Text(placeholder).foregroundStyle(Theme.searchHint))
                        .textFieldStyle(.plain)
                        .font(Type.label)
                }
            }
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(Type.meta)
                        .foregroundStyle(Theme.decorationOnly)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.Common.clear)
            }
        }
        .padding(.horizontal, Layout.Spacing.s + 1)
        .frame(height: 30)
        .background(Theme.editWell(for: scheme),
                    in: RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius, style: .continuous)
                .strokeBorder(Theme.hairline.opacity(0.7), lineWidth: 0.5)
        }
    }
}

struct GitHubFlowLayout: SwiftUI.Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var maxX: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            x += size.width + spacing
            maxX = max(maxX, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        let width = proposal.width ?? maxX
        return CGSize(width: width, height: subviews.isEmpty ? 0 : y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: LayoutSubviews, cache: inout ()) {
        let maxWidth = bounds.width
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y),
                          proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

struct GitHubNoticeBar: View {
    let text: String
    var isError = false

    var body: some View {
        Text(text)
            .font(Type.meta.weight(.medium))
            .foregroundStyle(isError ? Theme.errorText : Theme.textBody)
            .lineLimit(1)
            .help(text)
    }
}

struct GitHubEmptyState: View {
    let symbol: String
    let title: String
    var message: String?
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: Layout.Spacing.s) {
            Image(systemName: symbol)
                .font(Type.display)
                .foregroundStyle(Theme.decorationOnly)
                .symbolRenderingMode(.hierarchical)
                .accessibilityHidden(true)
            Text(title)
                .font(Type.body.weight(.semibold))
                .foregroundStyle(Theme.rowText)
                .multilineTextAlignment(.center)
            if let message, !message.isEmpty {
                Text(message)
                    .font(Type.label)
                    .foregroundStyle(Theme.textBody)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 400)
            }
            if let actionTitle, let action {
                GitHubPrimaryButton(title: actionTitle, action: action)
                    .padding(.top, Layout.Spacing.xs)
            }
        }
        .padding(Layout.Spacing.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Markdown 渲染

/// 轻量 Markdown 阅读器：标题、段落、列表、引用、代码块与行内样式。
/// 链接只允许 http/https，点击交给系统浏览器；不会自动加载远程图片。
struct GitHubMarkdownView: View {
    let source: String

    var body: some View {
        VStack(alignment: .leading, spacing: Layout.Spacing.s) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                blockView(block)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
        .environment(\.openURL, OpenURLAction { url in
            guard GitHubLinks.isSafeMarkdownURL(url) else { return .handled }
            NSWorkspace.shared.open(url)
            return .handled
        })
    }

    private enum Block {
        case heading(Int, String)
        case paragraph(String)
        case bullet(String)
        case numbered(String, String)
        case quote(String)
        case code(String)
        case rule
    }

    private var blocks: [Block] {
        var result: [Block] = []
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var index = 0
        var paragraph: [String] = []

        func flushParagraph() {
            let text = paragraph.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { result.append(.paragraph(text)) }
            paragraph.removeAll()
        }

        while index < lines.count {
            let raw = lines[index]
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") {
                flushParagraph()
                var code: [String] = []
                index += 1
                while index < lines.count, !lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    code.append(lines[index])
                    index += 1
                }
                result.append(.code(code.joined(separator: "\n")))
                index += 1
                continue
            }
            if line.isEmpty {
                flushParagraph()
                index += 1
                continue
            }
            if line.hasPrefix("#") {
                let hashes = line.prefix { $0 == "#" }.count
                if hashes >= 1, hashes <= 6 {
                    let text = line.dropFirst(hashes).trimmingCharacters(in: .whitespaces)
                    if !text.isEmpty {
                        flushParagraph()
                        result.append(.heading(hashes, text))
                        index += 1
                        continue
                    }
                }
            }
            if line == "---" || line == "***" || line == "___" {
                flushParagraph()
                result.append(.rule)
                index += 1
                continue
            }
            if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") {
                flushParagraph()
                result.append(.bullet(String(line.dropFirst(2))))
                index += 1
                continue
            }
            if line.hasPrefix("> ") {
                flushParagraph()
                result.append(.quote(String(line.dropFirst(2))))
                index += 1
                continue
            }
            if let (marker, text) = Self.numberedText(line) {
                flushParagraph()
                result.append(.numbered(marker, text))
                index += 1
                continue
            }
            paragraph.append(line)
            index += 1
        }
        flushParagraph()
        return result
    }

    private static func numberedText(_ line: String) -> (String, String)? {
        guard let dot = line.firstIndex(of: ".") else { return nil }
        let prefix = line[..<dot]
        guard !prefix.isEmpty, prefix.allSatisfy(\.isNumber) else { return nil }
        let rest = line[line.index(after: dot)...].trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? nil : ("\(prefix).", rest)
    }

    @ViewBuilder
    private func blockView(_ block: Block) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(inline(text))
                .font(headingFont(level))
                .foregroundStyle(Theme.rowText)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, level <= 2 ? Layout.Spacing.xs : 0)
        case .paragraph(let text):
            Text(inline(text))
                .font(Type.body)
                .foregroundStyle(Theme.rowText)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        case .bullet(let text):
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text("•").font(Type.body).foregroundStyle(Theme.textBody).frame(width: 8, alignment: .leading)
                Text(inline(text)).font(Type.body).foregroundStyle(Theme.rowText)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .numbered(let marker, let text):
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(marker)
                    .font(Type.body.monospacedDigit())
                    .foregroundStyle(Theme.textBody)
                    .frame(minWidth: 18, alignment: .leading)
                Text(inline(text)).font(Type.body).foregroundStyle(Theme.rowText)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .quote(let text):
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(Theme.hairline)
                    .frame(width: 2)
                Text(inline(text)).font(Type.body).foregroundStyle(Theme.textBody)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .code(let text):
            ScrollView(.horizontal) {
                Text(text)
                    .font(Type.mono(.meta))
                    .foregroundStyle(Theme.rowText)
                    .textSelection(.enabled)
                    .padding(Layout.Spacing.s)
            }
            .scrollIndicators(.hidden)
            .background(Theme.previewFill,
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        case .rule:
            Rectangle().fill(Theme.hairline).frame(height: 0.5)
        }
    }

    private func headingFont(_ level: Int) -> Font {
        switch level {
        case 1: return Type.panel.weight(.semibold)
        case 2: return Type.row.weight(.semibold)
        default: return Type.body.weight(.semibold)
        }
    }

    private func inline(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard var attributed = try? AttributedString(markdown: text, options: options) else {
            return AttributedString(text)
        }
        for run in attributed.runs {
            guard let url = run.link else { continue }
            if !GitHubLinks.isSafeMarkdownURL(url) {
                attributed[run.range].link = nil
            } else {
                attributed[run.range].foregroundColor = Theme.ink
                attributed[run.range].underlineStyle = .single
            }
        }
        return attributed
    }
}

// MARK: - 平台徽章

struct GitHubPlatformBadges: View {
    let platforms: [GitHubReleasePlatform]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(platforms, id: \.self) { platform in
                HStack(spacing: 3) {
                    Image(systemName: GitHubPlatform.symbol(platform))
                        .font(Type.micro)
                    Text(GitHubPlatform.title(platform))
                        .font(Type.micro.weight(.medium))
                }
                .foregroundStyle(Theme.textBody)
                .padding(.horizontal, 6)
                .frame(height: 18)
                .background(Theme.chipFill, in: Capsule())
            }
        }
    }
}
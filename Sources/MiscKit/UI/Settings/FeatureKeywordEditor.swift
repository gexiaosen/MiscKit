import AppKit
import MiscKitCore
import SwiftUI

/// 功能详情的关键词区入口：只承载启动器关键词、可选快捷入口词或会议号识别锚点词。
struct FeatureKeywordDetailPane: View {
    let toolID: ToolID

    var body: some View {
        Form {
            Section {
                FeatureKeywordEditor(toolID: toolID)
            } header: {
                FeatureKeywordSectionHeader(toolID: toolID)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}

/// Form 分组标题：按匹配方式切换标题；应用、文件额外标出「自动匹配为主」。
struct FeatureKeywordSectionHeader: View {
    let toolID: ToolID

    private var mode: FeatureMatchMode {
        FeatureCatalog.matchMode(for: toolID)
    }

    private var title: String {
        switch mode {
        case .autoPrimary: return L10n.Features.Keywords.sectionOptional
        case .anchor: return L10n.Features.Keywords.sectionMeeting
        default: return L10n.Features.Keywords.section
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(Type.body.weight(.semibold))
                .foregroundStyle(Theme.rowText)
            if mode == .autoPrimary {
                Text(L10n.Features.Keywords.badgeAutoPrimary)
                    .font(Type.micro.weight(.medium))
                    .foregroundStyle(Theme.textBody)
                    .padding(.horizontal, 6)
                    .frame(height: 18)
                    .background(Theme.chipFill, in: Capsule())
                    .overlay {
                        Capsule()
                            .strokeBorder(Theme.hairline.opacity(0.55), lineWidth: 0.5)
                    }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// 默认词只读展示，自定义词可增删；规则与持久化在 `FeatureKeywordStore`。
/// 界面保持安静：不铺说明段落，只留分组标题、默认词胶囊、我的词胶囊与添加行。
struct FeatureKeywordEditor: View {
    let toolID: ToolID

    @State private var store = FeatureKeywordStore.shared
    @State private var draft = ""
    @State private var errorMessage: String?
    @State private var inputFocused = false
    @State private var hoveringAdd = false
    @State private var hoveringClear = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let defaults = FeatureKeywordCatalog.defaultKeywords(for: toolID)
        let custom = store.customKeywords(for: toolID)
        VStack(alignment: .leading, spacing: 0) {
            sectionHeader(icon: "lock.fill", title: L10n.Features.Keywords.defaults)
                .padding(.bottom, Layout.Spacing.s + 2)

            GitHubFlowLayout(spacing: Layout.Spacing.s, lineSpacing: Layout.Spacing.s) {
                ForEach(defaults, id: \.self) { word in
                    FeatureKeywordChip(text: word, removable: false, onRemove: nil)
                }
            }

            Rectangle()
                .fill(Theme.hairline.opacity(0.55))
                .frame(height: 0.5)
                .padding(.vertical, Layout.Spacing.m)

            HStack(alignment: .center, spacing: Layout.Spacing.s) {
                sectionHeader(icon: nil, title: L10n.Features.Keywords.custom)
                Spacer(minLength: Layout.Spacing.s)
                if !custom.isEmpty {
                    clearButton
                }
            }
            .padding(.bottom, Layout.Spacing.s + 2)

            if !custom.isEmpty {
                GitHubFlowLayout(spacing: Layout.Spacing.s, lineSpacing: Layout.Spacing.s) {
                    ForEach(custom, id: \.self) { word in
                        FeatureKeywordChip(text: word, removable: true) {
                            remove(word)
                        }
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    }
                }
                .padding(.bottom, Layout.Spacing.m)
            }

            addRow

            if let errorMessage {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Image(systemName: "exclamationmark.circle.fill")
                        .font(Type.micro)
                    Text(errorMessage)
                        .font(Type.meta)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(Theme.errorText)
                .padding(.top, Layout.Spacing.s)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(GitHubMotion.animation(Layout.Motion.statusReveal), value: custom)
        .animation(GitHubMotion.animation(Layout.Motion.statusReveal), value: errorMessage)
        .onChange(of: draft) { _, _ in
            guard errorMessage != nil else { return }
            withAnimation(GitHubMotion.animation(Layout.Motion.statusReveal)) {
                errorMessage = nil
            }
        }
    }

    private func sectionHeader(icon: String?, title: String) -> some View {
        HStack(spacing: 5) {
            if let icon {
                Image(systemName: icon)
                    .font(Type.micro.weight(.semibold))
                    .foregroundStyle(Theme.secondaryText)
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(Type.meta.weight(.semibold))
                .foregroundStyle(Theme.textBody)
        }
    }

    private var clearButton: some View {
        Button { clearCustom() } label: {
            HStack(spacing: 4) {
                Image(systemName: "trash")
                    .font(Type.micro.weight(.semibold))
                Text(L10n.Features.Keywords.clear)
                    .font(Type.meta.weight(.medium))
            }
            .foregroundStyle(hoveringClear ? Theme.errorText : Theme.secondaryText)
            .padding(.horizontal, 7)
            .frame(height: 24)
            .background(hoveringClear ? Theme.errorFill : Color.clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(KeywordPressButtonStyle())
        .onHover { hoveringClear = $0 }
        .animation(GitHubMotion.animation(Layout.Motion.hoverFeedback), value: hoveringClear)
        .help(L10n.Features.Keywords.clear)
        .accessibilityLabel(L10n.Features.Keywords.clear)
    }

    private var canAdd: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var addRow: some View {
        HStack(spacing: 0) {
            FeatureKeywordInputField(text: $draft,
                                     placeholder: L10n.Features.Keywords.placeholder,
                                     onFocusChange: { inputFocused = $0 },
                                     onSubmit: addKeyword)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.leading, Layout.Spacing.m)
                .padding(.trailing, 6)

            Button(action: addKeyword) {
                HStack(spacing: 4) {
                    Image(systemName: "plus")
                        .font(Type.micro.weight(.bold))
                    Text(L10n.Features.Keywords.add)
                        .font(Type.label.weight(.semibold))
                }
                .foregroundStyle(canAdd ? Theme.inkInverted : Theme.secondaryText)
                .padding(.horizontal, Layout.Spacing.m)
                .frame(height: 26)
                .background(addButtonFill, in: Capsule())
                .contentShape(Capsule())
            }
            .buttonStyle(KeywordPressButtonStyle())
            .disabled(!canAdd)
            .onHover { hoveringAdd = $0 }
            .animation(GitHubMotion.animation(Layout.Motion.hoverFeedback), value: hoveringAdd)
            .padding(.trailing, 5)
        }
        .frame(height: 36)
        .background(Theme.editWell(for: scheme),
                    in: RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius, style: .continuous)
                .strokeBorder(fieldBorder, lineWidth: inputFocused || errorMessage != nil ? 1 : 0.5)
        }
        .animation(GitHubMotion.animation(Layout.Motion.hoverFeedback), value: inputFocused)
    }

    private var fieldBorder: Color {
        if errorMessage != nil { return Theme.errorText.opacity(0.75) }
        if inputFocused { return Theme.ink.opacity(0.38) }
        return Theme.hairline.opacity(0.7)
    }

    private var addButtonFill: Color {
        guard canAdd else { return Theme.chipFill }
        return hoveringAdd ? Theme.ink.opacity(0.84) : Theme.ink
    }

    private func addKeyword() {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try store.add(trimmed, to: toolID)
            draft = ""
            errorMessage = nil
        } catch {
            withAnimation(GitHubMotion.animation(Layout.Motion.statusReveal)) {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func remove(_ word: String) {
        store.remove(word, from: toolID)
        errorMessage = nil
    }

    private func clearCustom() {
        store.clearCustom(for: toolID)
        errorMessage = nil
    }
}

private struct FeatureKeywordChip: View {
    let text: String
    let removable: Bool
    let onRemove: (() -> Void)?

    @State private var hoveringRemove = false

    var body: some View {
        HStack(spacing: 2) {
            Text(text)
                .font(Type.label.weight(removable ? .medium : .regular))
                .foregroundStyle(removable ? Theme.rowText : Theme.textBody)
                .lineLimit(1)
            if removable, let onRemove {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(Type.micro.weight(.bold))
                        .foregroundStyle(hoveringRemove ? Theme.rowText : Theme.secondaryText)
                        .frame(width: 18, height: 18)
                        .background(hoveringRemove ? Theme.controlHoverFill : Color.clear, in: Circle())
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hoveringRemove = $0 }
                .animation(GitHubMotion.animation(Layout.Motion.hoverFeedback), value: hoveringRemove)
                .accessibilityLabel(L10n.Features.Keywords.remove(text))
                .help(L10n.Features.Keywords.remove(text))
            }
        }
        .padding(.leading, Layout.Spacing.m)
        .padding(.trailing, removable ? Layout.Spacing.xs : Layout.Spacing.m)
        .frame(height: 28)
        .background(removable ? Theme.multiSelectionFill : Color.clear, in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(Theme.hairline.opacity(removable ? 0.55 : 0.65), lineWidth: 0.5)
        }
    }
}

/// 按钮按压时轻微压缩反馈；时长走统一动效出口，减少动态效果下退化为即时状态。
private struct KeywordPressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(GitHubMotion.animation(Layout.Motion.hoverFeedback), value: configuration.isPressed)
    }
}

/// 放进 Form 后 SwiftUI `TextField` 会被强制右对齐；这里用 AppKit 字段钉死左对齐，
/// 并把字段在宿主视图里垂直居中（解决占位文字贴顶），同时接管回车与焦点状态。
private struct FeatureKeywordInputField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let onFocusChange: (Bool) -> Void
    let onSubmit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> KeywordInputHostView {
        let host = KeywordInputHostView()
        let field = host.field
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.alignment = .left
        field.font = .preferredFont(forTextStyle: .body)
        field.textColor = .labelColor
        field.placeholderString = placeholder
        field.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            field.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            field.centerYAnchor.constraint(equalTo: host.centerYAnchor),
        ])
        return host
    }

    func updateNSView(_ nsView: KeywordInputHostView, context: Context) {
        context.coordinator.parent = self
        let field = nsView.field
        field.alignment = .left
        field.font = .preferredFont(forTextStyle: .body)
        field.textColor = .labelColor
        field.placeholderString = placeholder
        if field.stringValue != text {
            field.stringValue = text
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize,
                      nsView: KeywordInputHostView,
                      context: Context) -> CGSize? {
        let intrinsic = nsView.field.intrinsicContentSize
        return CGSize(width: max(0, proposal.width ?? intrinsic.width),
                      height: proposal.height ?? intrinsic.height)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: FeatureKeywordInputField
        init(_ parent: FeatureKeywordInputField) { self.parent = parent }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            if parent.text != field.stringValue {
                parent.text = field.stringValue
            }
        }

        func controlTextDidBeginEditing(_ obj: Notification) {
            parent.onFocusChange(true)
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            parent.onFocusChange(false)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                parent.onSubmit()
                return true
            }
            return false
        }
    }
}

/// 宿主视图撑满输入容器，NSTextField 用 centerY 约束垂直居中；
/// 点击输入框上下留白也能让字段获得焦点。
private final class KeywordInputHostView: NSView {
    let field = NSTextField()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(field)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(field)
    }
}

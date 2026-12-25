import MiscKitCore
import SwiftUI

private enum QuickContentFormField: Hashable {
    case linkKeyword, linkName, linkTemplate
    case snippetKeyword, snippetTitle, snippetContent
}

@MainActor
private enum QuickContentFormGauge {
    static let labelWidthZH: CGFloat = 56
    static let labelWidthEN: CGFloat = 84
    static let fieldHeight: CGFloat = 30
    static let editorHeight: CGFloat = 96
    static let editorInset: CGFloat = 6
    static let editorTextInsetX: CGFloat = 4
    static let labelTopPadding: CGFloat = 8
    /// 与侧栏第一个页签的顶边同高，切换控件不悬在标题栏里。
    static let switchTopInset: CGFloat = SettingsChrome.contentEdge + Layout.Spacing.xl
    /// 顶部切换轨道相对页面左缘的内缩：与分组表单卡片（「已保存 / 新增」那两块）的左缘齐平。
    static let switchLeading: CGFloat = 20
}

/// 单行输入框的 AppKit 封装。
/// SwiftUI 的 `TextField` 放进 `Form` 后，macOS 会把底层 `NSTextField.alignment`
/// 强制成 `.right`（`.multilineTextAlignment(.leading)` 也压不住），光标会跑到最右端。
/// 这里直接用 `NSTextField` 并钉死左对齐，同时把自身宽度报满，避免被 `Form` 挤成窄条。
private struct QuickContentTextField: NSViewRepresentable {
    @Binding var text: String
    let focused: Bool
    let onFocus: () -> Void
    let onBlur: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let view = NSTextField()
        view.isBordered = false
        view.drawsBackground = false
        view.focusRingType = .none
        view.alignment = .left
        view.font = .preferredFont(forTextStyle: .body)
        view.textColor = .labelColor
        view.usesSingleLineMode = true
        view.cell?.wraps = false
        view.cell?.isScrollable = true
        view.delegate = context.coordinator
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultLow, for: .vertical)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        return view
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.parent = self
        nsView.alignment = .left
        nsView.font = .preferredFont(forTextStyle: .body)
        nsView.textColor = .labelColor
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
        if focused, nsView.currentEditor() == nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak nsView, weak coordinator = context.coordinator] in
                guard let nsView, let coordinator,
                      coordinator.parent.focused,
                      nsView.currentEditor() == nil,
                      let window = nsView.window else { return }
                if window.firstResponder !== nsView {
                    window.makeFirstResponder(nsView)
                }
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize,
                      nsView: NSTextField,
                      context: Context) -> CGSize? {
        // 只占文字自身高度，交给外层 30pt 输入区垂直居中；
        // 若把 30pt 直接给 NSTextField，光标会从输入区顶部起画，看起来比占位文字高半截。
        let intrinsic = nsView.intrinsicContentSize
        return CGSize(width: max(0, proposal.width ?? intrinsic.width),
                      height: intrinsic.height)
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: QuickContentTextField
        init(_ parent: QuickContentTextField) { self.parent = parent }

        func controlTextDidBeginEditing(_ obj: Notification) {
            parent.onFocus()
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let view = obj.object as? NSTextField else { return }
            if parent.text != view.stringValue {
                parent.text = view.stringValue
            }
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            parent.onBlur()
        }
    }
}

/// 设置「快捷内容」页：网址（Quicklink）与文本片段（Snippet）两套增删改。
/// 编辑区就在这一页里，不上弹窗 —— 整个 App 只有面板和设置两个窗口。
struct QuickContentPane: View {
    enum Mode: String, CaseIterable, Identifiable {
        case links, snippets
        var id: String { rawValue }
        var title: String {
            switch self {
            case .links: return L10n.QuickContent.Mode.links
            case .snippets: return L10n.QuickContent.Mode.snippets
            }
        }
    }

    @Environment(\.appLanguage) private var appLanguage
    @Environment(\.colorScheme) private var scheme
    @State private var mode: Mode
    private let showsModeSwitch: Bool
    @State private var activeField: QuickContentFormField?
    @FocusState private var editorFocused: Bool

    // 网址
    @State private var linkStore = QuicklinkStore.shared
    @State private var editingLinkID: UUID?
    @State private var linkKeyword = ""
    @State private var linkTitle = ""
    @State private var linkTemplate = ""
    @State private var linkError: String?

    // 文本片段
    @State private var snippetStore = SnippetStore.shared
    @State private var editingSnippetID: UUID?
    @State private var snippetKeyword = ""
    @State private var snippetTitle = ""
    @State private var snippetContent = ""
    @State private var snippetError: String?

    init(initialMode: Mode = .links, showsModeSwitch: Bool = true) {
        self.showsModeSwitch = showsModeSwitch
        _mode = State(initialValue: initialMode)
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        if env["MISCKIT_DEBUG_QUICKCONTENT_MODE"] == "snippets" {
            _mode = State(initialValue: .snippets)
        }
        if env["MISCKIT_DEBUG_PREFILL_QUICKCONTENT"] == "1" {
            _snippetTitle = State(initialValue: "abc 测试")
        }
        #endif
    }

    var body: some View {
        let _ = appLanguage
        VStack(alignment: .leading, spacing: 0) {
            // 切换控件直接落在页面底衬上：不再套一层分组卡片，少一层框和底色。
            if showsModeSwitch {
                HStack(spacing: Layout.Spacing.s) {
                    QuickContentModeSwitch(mode: $mode)
                    Spacer(minLength: 0)
                }
                .padding(.leading, QuickContentFormGauge.switchLeading)
                .padding(.trailing, QuickContentFormGauge.switchLeading)
                .padding(.top, QuickContentFormGauge.switchTopInset)
                .padding(.bottom, Layout.Spacing.xs)
            }

            Form {
                switch mode {
                case .links:
                    linkSections
                case .snippets:
                    snippetSections
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            // 顶部留白交给上面的切换行，表单不再重复垫一层。
            .contentMargins(.top, 0, for: .scrollContent)
        }
        .onChange(of: mode) { _, _ in
            activeField = nil
            editorFocused = false
        }
        .onAppear {
            #if DEBUG
            switch ProcessInfo.processInfo.environment["MISCKIT_DEBUG_FOCUS_QUICKCONTENT"] {
            case "snippets":
                DispatchQueue.main.async {
                    activeField = .snippetContent
                    editorFocused = true
                }
            case "title":
                DispatchQueue.main.async { activeField = .snippetTitle }
            case "keyword":
                DispatchQueue.main.async { activeField = .snippetKeyword }
            default:
                break
            }
            #endif
        }
    }

    private var labelWidth: CGFloat {
        appLanguage.resolved == .en ? QuickContentFormGauge.labelWidthEN
            : QuickContentFormGauge.labelWidthZH
    }

    // MARK: - 网址

    @ViewBuilder
    private var linkSections: some View {
        Section {
            if linkStore.links.isEmpty {
                Text(L10n.Quicklink.empty)
                    .foregroundStyle(Theme.secondaryText)
            }
            ForEach(linkStore.links) { link in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: Layout.Spacing.xs) {
                        Text(link.title)
                        Text("\(link.keyword)  →  \(link.template)")
                            .font(Type.meta)
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: Layout.Spacing.s)
                    Button(L10n.Common.edit) { load(link) }
                        .buttonStyle(.link)
                    Button {
                        do {
                            try linkStore.remove(id: link.id)
                            linkError = nil
                            if editingLinkID == link.id { resetLink() }
                        } catch {
                            linkError = error.localizedDescription
                        }
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(L10n.Quicklink.deleteA11y(link.title))
                }
            }
        } header: {
            Text(L10n.Quicklink.savedHeader)
        }

        Section {
            VStack(alignment: .leading, spacing: Layout.Spacing.s) {
                fieldRow(L10n.Quicklink.keywordField) {
                    textField(L10n.QuickContent.keywordPlaceholder,
                              text: $linkKeyword, field: .linkKeyword)
                }
                fieldRow(L10n.Quicklink.nameField) {
                    textField("", text: $linkTitle, field: .linkName)
                }
                fieldRow(L10n.Quicklink.templateLabel) {
                    textField(L10n.Quicklink.templateField,
                              text: $linkTemplate, field: .linkTemplate)
                }
                if let linkError {
                    errorLabel(linkError)
                }
                actionRow(editing: editingLinkID != nil,
                          commit: commitLink, cancel: resetLink)
            }
            .padding(.vertical, Layout.Spacing.xs)
        } header: {
            Text(editingLinkID == nil ? L10n.Quicklink.sectionNew : L10n.Common.edit)
        }
    }

    private func load(_ link: Quicklink) {
        editingLinkID = link.id
        linkKeyword = link.keyword
        linkTitle = link.title
        linkTemplate = link.template
        linkError = nil
        activeField = nil
    }

    private func resetLink() {
        editingLinkID = nil
        linkKeyword = ""
        linkTitle = ""
        linkTemplate = ""
        linkError = nil
        activeField = nil
    }

    private func commitLink() {
        let link = Quicklink(id: editingLinkID ?? UUID(), keyword: linkKeyword,
                             title: linkTitle, template: linkTemplate)
        do {
            if editingLinkID == nil {
                try linkStore.add(link)
            } else {
                try linkStore.update(link)
            }
            resetLink()
        } catch {
            linkError = error.localizedDescription
        }
    }

    // MARK: - 文本片段

    @ViewBuilder
    private var snippetSections: some View {
        Section {
            if snippetStore.snippets.isEmpty {
                Text(L10n.Snippet.empty)
                    .foregroundStyle(Theme.secondaryText)
            }
            ForEach(snippetStore.snippets) { snippet in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: Layout.Spacing.xs) {
                        Text(snippet.title)
                        Text("\(snippet.keyword)  →  \(preview(snippet.content))")
                            .font(Type.meta)
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: Layout.Spacing.s)
                    Button(L10n.Common.edit) { load(snippet) }
                        .buttonStyle(.link)
                    Button {
                        do {
                            try snippetStore.remove(id: snippet.id)
                            snippetError = nil
                            if editingSnippetID == snippet.id { resetSnippet() }
                        } catch {
                            snippetError = error.localizedDescription
                        }
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(L10n.Snippet.deleteA11y(snippet.title))
                }
            }
        } header: {
            Text(L10n.Snippet.savedHeader)
        }

        Section {
            VStack(alignment: .leading, spacing: Layout.Spacing.s) {
                fieldRow(L10n.Snippet.keywordField) {
                    textField(L10n.QuickContent.keywordPlaceholder,
                              text: $snippetKeyword, field: .snippetKeyword)
                }
                fieldRow(L10n.Snippet.titleField) {
                    textField("", text: $snippetTitle, field: .snippetTitle)
                }
                fieldRow(L10n.Snippet.contentField) {
                    editorField(L10n.Snippet.contentPlaceholder,
                                text: $snippetContent, field: .snippetContent)
                }
                if let snippetError {
                    errorLabel(snippetError)
                }
                actionRow(editing: editingSnippetID != nil,
                          commit: commitSnippet, cancel: resetSnippet)
            }
            .padding(.vertical, Layout.Spacing.xs)
        } header: {
            Text(editingSnippetID == nil ? L10n.Snippet.sectionNew : L10n.Common.edit)
        } footer: {
            Text(L10n.Snippet.placeholdersHelp)
                .font(Type.meta)
                .foregroundStyle(Theme.secondaryText)
        }
    }

    private func preview(_ content: String) -> String {
        content.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private func load(_ snippet: Snippet) {
        editingSnippetID = snippet.id
        snippetKeyword = snippet.keyword
        snippetTitle = snippet.title
        snippetContent = snippet.content
        snippetError = nil
        activeField = nil
        editorFocused = false
    }

    private func resetSnippet() {
        editingSnippetID = nil
        snippetKeyword = ""
        snippetTitle = ""
        snippetContent = ""
        snippetError = nil
        activeField = nil
        editorFocused = false
    }

    private func commitSnippet() {
        let snippet = Snippet(id: editingSnippetID ?? UUID(), keyword: snippetKeyword,
                              title: snippetTitle, content: snippetContent)
        do {
            if editingSnippetID == nil {
                try snippetStore.add(snippet)
            } else {
                try snippetStore.update(snippet)
            }
            resetSnippet()
        } catch {
            snippetError = error.localizedDescription
        }
    }

    // MARK: - 表单行

    private func fieldRow<Content: View>(_ label: String,
                                         @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .top, spacing: Layout.Spacing.m) {
            QuickContentFieldLabel(text: label, width: labelWidth)
                .padding(.top, QuickContentFormGauge.labelTopPadding)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func textField(_ placeholder: String,
                           text: Binding<String>,
                           field: QuickContentFormField) -> some View {
        let shape = RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius,
                                     style: .continuous)
        let focused = activeField == field
        return ZStack(alignment: .leading) {
            shape.fill(Theme.editWell(for: scheme))
                .contentShape(shape)
                .onTapGesture { activeField = field }
            if text.wrappedValue.isEmpty && !placeholder.isEmpty {
                Text(placeholder)
                    .font(Type.body)
                    .foregroundStyle(Theme.searchHint)
                    .padding(.horizontal, Layout.SpacingValue.rowPadding)
                    .allowsHitTesting(false)
            }
            QuickContentTextField(text: text,
                                  focused: focused,
                                  onFocus: { activeField = field },
                                  onBlur: {
                                      if activeField == field { activeField = nil }
                                  })
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Layout.SpacingValue.rowPadding)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: QuickContentFormGauge.fieldHeight)
    }

    private func editorField(_ placeholder: String,
                             text: Binding<String>,
                             field: QuickContentFormField) -> some View {
        let shape = RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius,
                                     style: .continuous)
        return ZStack(alignment: .topLeading) {
            TextEditor(text: text)
                .font(Type.body)
                .foregroundStyle(Theme.rowText)
                .scrollContentBackground(.hidden)
                .focused($editorFocused)
                .focusEffectDisabled()
                .frame(height: QuickContentFormGauge.editorHeight)
                .onChange(of: editorFocused) { _, isFocused in
                    if isFocused {
                        activeField = field
                    } else if activeField == field {
                        activeField = nil
                    }
                }
            if text.wrappedValue.isEmpty {
                Text(placeholder)
                    .font(Type.body)
                    .foregroundStyle(Theme.searchHint)
                    .padding(.horizontal, QuickContentFormGauge.editorTextInsetX)
                    .allowsHitTesting(false)
            }
        }
        .padding(QuickContentFormGauge.editorInset)
        .background {
            shape.fill(Theme.editWell(for: scheme))
                .contentShape(shape)
                .onTapGesture {
                    activeField = field
                    editorFocused = true
                }
        }
    }

    private func errorLabel(_ text: String) -> some View {
        Text(text)
            .font(Type.meta)
            .foregroundStyle(Theme.errorText)
    }

    private func actionRow(editing: Bool,
                           commit: @escaping () -> Void,
                           cancel: @escaping () -> Void) -> some View {
        HStack(spacing: Layout.Spacing.s) {
            Spacer(minLength: 0)
            if editing {
                Button(L10n.Common.cancel, action: cancel)
            }
            Button(editing ? L10n.Common.save : L10n.Common.add, action: commit)
                .keyboardShortcut(.defaultAction)
        }
    }
}

/// 字段标题：中文短标签按固定列宽分散对齐（2/3/4 字左右铺满同一列），
/// 英文保持左对齐；两列之间对齐后输入框形成一条整齐的左边界。
private struct QuickContentFieldLabel: View {
    let text: String
    let width: CGFloat

    private var isCJK: Bool {
        text.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
    }

    var body: some View {
        Group {
            if isCJK {
                // 首字贴左、末字贴右，中间用弹性空隙均分——2/3/4 字标签的左右外沿才真正对齐。
                HStack(spacing: 0) {
                    ForEach(Array(text.enumerated()), id: \.offset) { index, character in
                        Text(String(character))
                        if index < text.count - 1 {
                            Spacer(minLength: 0)
                        }
                    }
                }
                .frame(width: width, alignment: .leading)
            } else {
                Text(text)
                    .lineLimit(1)
            }
        }
        .font(Type.label)
        .foregroundStyle(Theme.textBody)
        .frame(width: width, alignment: isCJK ? .center : .leading)
    }
}

/// 「快捷内容」顶部两段切换：紧凑胶囊轨 + 墨色滑块。
/// 轨道 28pt、内胶囊 24pt、每段等宽 88pt；外轨圆角 9，内胶囊按同心推导 7。
/// 字体只用 `Type.label`，选中态与面板里的 ChipGroup 同一套墨色反白语言。
private struct QuickContentModeSwitch: View {
    @Binding var mode: QuickContentPane.Mode
    @Namespace private var pill
    @State private var settings = AppSettings.shared
    @State private var a11y = AccessibilityPreferences.shared
    @State private var hovered: QuickContentPane.Mode?

    private var trackRadius: CGFloat { Layout.Metric.segmentedTrackCornerRadius }
    private var itemRadius: CGFloat {
        Layout.concentric(trackRadius, inset: Layout.Metric.segmentedTrackInset)
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(QuickContentPane.Mode.allCases) { item in
                segment(item)
            }
        }
        .padding(Layout.Metric.segmentedTrackInset)
        .background(Theme.chipFill,
                    in: RoundedRectangle(cornerRadius: trackRadius, style: .continuous))
        .animation(hoverAnimation, value: hovered)
    }

    private func segment(_ item: QuickContentPane.Mode) -> some View {
        let selected = item == mode
        let shape = RoundedRectangle(cornerRadius: itemRadius, style: .continuous)
        return Button {
            guard item != mode else { return }
            withAnimation(switchAnimation) { mode = item }
        } label: {
            Text(item.title)
                .font(Type.label.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? Theme.chipSelectedText : Theme.textBody)
                .lineLimit(1)
                .frame(width: Layout.Metric.segmentedItemWidth,
                       height: Layout.Metric.segmentedItemHeight)
                .contentShape(shape)
        }
        .buttonStyle(.plain)
        .background {
            if selected {
                shape
                    .fill(Theme.ink)
                    .matchedGeometryEffect(id: "quick-content-mode-pill", in: pill)
            } else if hovered == item {
                shape.fill(Theme.controlHoverFill)
            }
        }
        .onHover { inside in
            if inside {
                hovered = item
            } else if hovered == item {
                hovered = nil
            }
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var switchAnimation: Animation? {
        let duration = a11y.motionDuration(Layout.Motion.tabSwitch, scale: settings.motionScale)
        return duration > 0 ? .easeOut(duration: duration) : nil
    }

    private var hoverAnimation: Animation? {
        let duration = a11y.motionDuration(Layout.Motion.hoverFeedback, scale: settings.motionScale)
        return duration > 0 ? .easeOut(duration: duration) : nil
    }
}

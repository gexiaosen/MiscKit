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
    static let editorHeight: CGFloat = 96
    static let editorInset: CGFloat = 6
    static let labelTopPadding: CGFloat = 8
    /// 与侧栏第一个页签的顶边同高，切换控件不悬在标题栏里。
    static let switchTopInset: CGFloat = SettingsChrome.contentEdge + Layout.Spacing.xl
    /// 顶部切换轨道相对页面左缘的内缩：与分组表单卡片（「已保存 / 新增」那两块）的左缘齐平。
    static let switchLeading: CGFloat = 20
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
                    MKSegmented(items: QuickContentPane.Mode.allCases,
                                title: { $0.title },
                                selection: $mode)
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
                    MKButton(title: L10n.Common.edit, kind: .text) { load(link) }
                    MKButton(symbol: "trash", kind: .text, destructive: true,
                             label: L10n.Quicklink.deleteA11y(link.title)) {
                        do {
                            try linkStore.remove(id: link.id)
                            linkError = nil
                            if editingLinkID == link.id { resetLink() }
                        } catch {
                            linkError = error.localizedDescription
                        }
                    }
                }
            }
        } header: {
            Text(L10n.Quicklink.savedHeader)
        }

        Section {
            VStack(alignment: .leading, spacing: Layout.Spacing.s) {
                fieldRow(L10n.Quicklink.keywordField) {
                    textField(L10n.Quicklink.keywordField, text: $linkKeyword, field: .linkKeyword)
                }
                fieldRow(L10n.Quicklink.nameField) {
                    textField(L10n.Quicklink.nameField, text: $linkTitle, field: .linkName)
                }
                fieldRow(L10n.Quicklink.templateLabel) {
                    textField(L10n.Quicklink.templateLabel, text: $linkTemplate, field: .linkTemplate)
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
                    MKButton(title: L10n.Common.edit, kind: .text) { load(snippet) }
                    MKButton(symbol: "trash", kind: .text, destructive: true,
                             label: L10n.Snippet.deleteA11y(snippet.title)) {
                        do {
                            try snippetStore.remove(id: snippet.id)
                            snippetError = nil
                            if editingSnippetID == snippet.id { resetSnippet() }
                        } catch {
                            snippetError = error.localizedDescription
                        }
                    }
                }
            }
        } header: {
            Text(L10n.Snippet.savedHeader)
        }

        Section {
            VStack(alignment: .leading, spacing: Layout.Spacing.s) {
                fieldRow(L10n.Snippet.keywordField) {
                    textField(L10n.Snippet.keywordField, text: $snippetKeyword, field: .snippetKeyword)
                }
                fieldRow(L10n.Snippet.titleField) {
                    textField(L10n.Snippet.titleField, text: $snippetTitle, field: .snippetTitle)
                }
                fieldRow(L10n.Snippet.contentField) {
                    editorField(L10n.Snippet.contentField, text: $snippetContent, field: .snippetContent)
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

    /// 左侧字段名已经是可见标签，壳内不再放占位文字（占位只留给没有标签的独立输入）。
    private func textField(_ label: String,
                           text: Binding<String>,
                           field: QuickContentFormField) -> some View {
        MKTextField(text: text,
                    label: label,
                    focused: activeField == field,
                    onFocusChange: { focused in
                        if focused {
                            activeField = field
                        } else if activeField == field {
                            activeField = nil
                        }
                    })
    }

    private func editorField(_ label: String,
                             text: Binding<String>,
                             field: QuickContentFormField) -> some View {
        let shape = RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius,
                                     style: .continuous)
        return TextEditor(text: text)
            .font(Type.body)
            .foregroundStyle(Theme.rowText)
            .scrollContentBackground(.hidden)
            .focused($editorFocused)
            .focusEffectDisabled()
            .accessibilityLabel(label)
            .frame(height: QuickContentFormGauge.editorHeight)
            .onChange(of: editorFocused) { _, isFocused in
                if isFocused {
                    activeField = field
                } else if activeField == field {
                    activeField = nil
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
                MKButton(title: L10n.Common.cancel, kind: .secondary, action: cancel)
            }
            MKButton(title: editing ? L10n.Common.save : L10n.Common.add,
                     kind: .primary, isDefault: true, action: commit)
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

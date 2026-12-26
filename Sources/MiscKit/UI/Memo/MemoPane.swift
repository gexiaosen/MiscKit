import AppKit
import MiscKitCore
import SwiftUI

/// 备忘工作区：左侧可搜索列表 + 右侧编辑，自动保存；置顶项排在前面。
struct MemoPane: View {
    static let contentHeight: CGFloat = 420

    private enum Gauge {
        static let listWidth: CGFloat = 204
        static let bodyHeight: CGFloat = 360
        static let footerHeight: CGFloat = 24
        static let saveDelay = Duration.milliseconds(350)
    }

    let seed: String

    @Environment(\.appLanguage) private var appLanguage
    @Environment(\.colorScheme) private var scheme
    @State private var store = MemoStore.shared
    @State private var selectedID: UUID?
    @State private var draft = ""
    @State private var query = ""
    @State private var notice: String?
    @State private var saveError: String?
    @State private var noticeTask: Task<Void, Never>?
    @State private var confirmDelete = false
    @State private var didLoad = false
    @State private var hoveredID: UUID?
    @FocusState private var editorFocused: Bool

    init(seed: String = "") {
        self.seed = seed
    }

    var body: some View {
        let _ = appLanguage
        VStack(alignment: .leading, spacing: Layout.Spacing.m) {
            HStack(alignment: .top, spacing: Layout.Spacing.m) {
                listColumn
                    .frame(width: Gauge.listWidth)
                editorColumn
            }
            .frame(height: Gauge.bodyHeight)
            footer
                .frame(height: Gauge.footerHeight)
        }
        .padding(.horizontal, Layout.Metric.barTextInset)
        .padding(.vertical, Layout.Spacing.m)
        .frame(height: Self.contentHeight, alignment: .top)
        .onAppear(perform: loadInitialState)
        .onDisappear {
            _ = commitDraft()
            noticeTask?.cancel()
        }
        .task(id: draft) {
            await autosaveDraft()
        }
        .alert(L10n.Memo.deleteTitle, isPresented: $confirmDelete) {
            Button(L10n.Common.cancel, role: .cancel) {}
            Button(L10n.Memo.delete, role: .destructive) { deleteSelected() }
        } message: {
            Text(L10n.Memo.deleteMessage)
        }
    }

    // MARK: - 数据视图

    private var selectedMemo: Memo? {
        selectedID.flatMap { store.memo(id: $0) }
    }

    /// 置顶项永远排在前面；两组内部保持 store / 搜索原有顺序。
    private var visibleMemos: [Memo] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = term.isEmpty ? store.memos : store.search(term)
        return base.filter(\.pinned) + base.filter { !$0.pinned }
    }

    // MARK: - 列表

    private var listColumn: some View {
        VStack(alignment: .leading, spacing: Layout.Spacing.s) {
            HStack(spacing: Layout.Spacing.s) {
                Text(L10n.Memo.header)
                    .font(Type.meta.weight(.medium))
                    .foregroundStyle(Theme.secondaryText)
                Text(String(store.memos.count))
                    .font(Type.meta)
                    .foregroundStyle(Theme.secondaryText)
                    .monospacedDigit()
                Spacer(minLength: 0)
                PanelTextButton(title: L10n.Memo.new) { startNew() }
            }
            .frame(height: 24)

            GitHubSearchField(placeholder: L10n.Memo.searchPlaceholder, text: $query)

            if store.memos.isEmpty {
                emptyListState
            } else if visibleMemos.isEmpty {
                noMatchState
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(visibleMemos) { memo in
                            memoRow(memo)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .animation(GitHubMotion.animation(Layout.Motion.workspaceSwitch),
                           value: visibleMemos.map(\.id))
            }
        }
    }

    private var emptyListState: some View {
        VStack(spacing: Layout.Spacing.s) {
            Image(systemName: "note.text")
                .font(Type.panel)
                .foregroundStyle(Theme.decorationOnly)
                .accessibilityHidden(true)
            Text(L10n.Memo.emptyTitle)
                .font(Type.label.weight(.medium))
                .foregroundStyle(Theme.textBody)
            Text(L10n.Memo.emptyList)
                .font(Type.meta)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Layout.Spacing.s)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var noMatchState: some View {
        VStack(spacing: Layout.Spacing.s) {
            Image(systemName: "magnifyingglass")
                .font(Type.panel)
                .foregroundStyle(Theme.decorationOnly)
                .accessibilityHidden(true)
            Text(L10n.Memo.noMatches)
                .font(Type.meta)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, Layout.Spacing.s)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func memoRow(_ memo: Memo) -> some View {
        let selected = memo.id == selectedID
        let hovered = memo.id == hoveredID
        let shape = RoundedRectangle(cornerRadius: Layout.Metric.tileCornerRadius, style: .continuous)
        return Button {
            select(memo)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: Layout.Spacing.xs) {
                    Text(memo.title)
                        .font(Type.label.weight(selected ? .semibold : .regular))
                        .foregroundStyle(Theme.rowText)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if memo.pinned {
                        Image(systemName: "pin.fill")
                            .font(Type.micro)
                            .foregroundStyle(Theme.secondaryText)
                            .accessibilityLabel(L10n.Memo.pinned)
                    }
                }
                Text(memo.preview)
                    .font(Type.meta)
                    .foregroundStyle(Theme.textBody)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Layout.Spacing.s)
            .padding(.vertical, 6)
            .background(selected ? Theme.chipFill : (hovered ? Theme.controlHoverFill : Color.clear), in: shape)
            .overlay {
                shape.strokeBorder(selected ? Theme.hairline.opacity(0.8) : Color.clear, lineWidth: 0.5)
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside {
                hoveredID = memo.id
            } else if hoveredID == memo.id {
                hoveredID = nil
            }
        }
        .animation(GitHubMotion.animation(Layout.Motion.hoverFeedback), value: hovered)
        .animation(GitHubMotion.animation(Layout.Motion.hoverFeedback), value: selected)
    }

    // MARK: - 编辑区

    private var editorColumn: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius, style: .continuous)
                .fill(Theme.editWell(for: scheme))
            TextEditor(text: $draft)
                .font(Type.body)
                .foregroundStyle(Theme.rowText)
                .scrollContentBackground(.hidden)
                .padding(Layout.Spacing.s)
                .focused($editorFocused)
            if draft.isEmpty {
                editorPlaceholder
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius, style: .continuous)
                .strokeBorder(editorFocused ? Theme.ink.opacity(0.36) : Theme.hairline,
                              lineWidth: editorFocused ? 1 : 0.5)
        }
        .animation(GitHubMotion.animation(Layout.Motion.hoverFeedback), value: editorFocused)
    }

    /// 输入法组合阶段 `draft` 仍是空串，但字段编辑器里已有 marked text；
    /// 这里跟着字段编辑器的组合态隐藏占位词，避免「写点什么…」从拼音后面露出来。
    @ViewBuilder
    private var editorPlaceholder: some View {
        if editorFocused {
            TimelineView(.periodic(from: .now, by: 0.1)) { _ in
                if !isComposingText {
                    placeholderText
                }
            }
        } else {
            placeholderText
        }
    }

    private var placeholderText: some View {
        Text(L10n.Memo.placeholder)
            .font(Type.body)
            .foregroundStyle(Theme.searchHint)
            .padding(.horizontal, Layout.Spacing.m + 1)
            .padding(.vertical, Layout.Spacing.s + 1)
            .allowsHitTesting(false)
    }

    private var isComposingText: Bool {
        (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() ?? false
    }

    // MARK: - 底栏

    private var footer: some View {
        HStack(spacing: Layout.Spacing.s) {
            statusLabel
            if !draft.isEmpty {
                Text(L10n.Memo.charCount(draft.count))
                    .font(Type.meta)
                    .foregroundStyle(Theme.secondaryText)
                    .monospacedDigit()
            }
            if let notice {
                Text(notice)
                    .font(Type.meta.weight(.medium))
                    .foregroundStyle(Theme.successText)
                    .transition(.opacity)
            }
            Spacer(minLength: 0)
            PanelTextButton(title: selectedMemo?.pinned == true ? L10n.Memo.unpin : L10n.Memo.pin,
                            enabled: selectedMemo != nil) {
                togglePin()
            }
            PanelTextButton(title: L10n.Memo.copy,
                            enabled: !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) {
                copyDraft()
            }
            PanelTextButton(title: L10n.Memo.delete, enabled: selectedID != nil) {
                confirmDelete = true
            }
        }
    }

    @ViewBuilder
    private var statusLabel: some View {
        Group {
            if let saveError {
                Text(saveError)
                    .foregroundStyle(Theme.errorText)
                    .lineLimit(1)
                    .help(saveError)
            } else if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if selectedID != nil {
                    Text(L10n.Memo.emptyNotSaved)
                        .foregroundStyle(Theme.warningText)
                }
            } else if let memo = selectedMemo {
                if memo.text == draft {
                    Text(L10n.Memo.saved)
                        .foregroundStyle(Theme.textBody)
                } else {
                    Text(L10n.Memo.saving)
                        .foregroundStyle(Theme.secondaryText)
                }
            } else {
                Text(L10n.Memo.saving)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .font(Type.meta)
    }

    // MARK: - 状态流转

    private func loadInitialState() {
        guard !didLoad else { return }
        didLoad = true
        let trimmedSeed = seed.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSeed.isEmpty {
            // 先留下草稿；即使落盘失败，也不能把带进来的文字清掉。
            draft = trimmedSeed
            do {
                if let memo = try store.add(text: trimmedSeed) {
                    selectedID = memo.id
                    saveError = nil
                }
            } catch {
                saveError = error.localizedDescription
            }
        } else if let first = visibleMemos.first ?? store.memos.first {
            selectedID = first.id
            draft = first.text
        } else {
            selectedID = nil
            draft = ""
        }
        editorFocused = true
    }

    private func select(_ memo: Memo) {
        guard memo.id != selectedID else { return }
        guard commitDraft() else { return }
        selectedID = memo.id
        draft = memo.text
        notice = nil
        saveError = nil
        editorFocused = true
    }

    private func startNew() {
        guard commitDraft() else { return }
        query = ""
        selectedID = nil
        draft = ""
        notice = nil
        saveError = nil
        editorFocused = true
    }

    private func togglePin() {
        guard let id = selectedID, let memo = store.memo(id: id) else { return }
        do {
            _ = try store.setPinned(id: id, pinned: !memo.pinned)
            saveError = nil
        } catch {
            saveError = error.localizedDescription
        }
    }

    private func deleteSelected() {
        guard let id = selectedID else { return }
        do {
            try store.remove(id: id)
            saveError = nil
        } catch {
            saveError = error.localizedDescription
            return
        }
        notice = nil
        let remaining = visibleMemos
        if remaining.isEmpty && !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            query = ""
        }
        if let next = remaining.first ?? store.memos.first {
            selectedID = next.id
            draft = next.text
        } else {
            selectedID = nil
            draft = ""
        }
        editorFocused = true
    }

    /// 同步落盘当前草稿。失败时保留草稿和原选中项，并禁止继续切走造成二次丢失。
    @discardableResult
    private func commitDraft() -> Bool {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            if let id = selectedID {
                guard !trimmed.isEmpty else { return true }
                _ = try store.update(id: id, text: draft)
            } else if !trimmed.isEmpty {
                if let memo = try store.add(text: draft) {
                    selectedID = memo.id
                }
            }
            saveError = nil
            return true
        } catch {
            saveError = error.localizedDescription
            return false
        }
    }

    private func autosaveDraft() async {
        if let id = selectedID, let memo = store.memo(id: id), memo.text == draft {
            return
        }
        if selectedID == nil,
           draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return
        }
        try? await Task.sleep(for: Gauge.saveDelay)
        guard !Task.isCancelled else { return }
        _ = commitDraft()
    }

    private func copyDraft() {
        let text = draft
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        ClipboardGuard.shared.write(text)
        notice = L10n.Memo.copied
        noticeTask?.cancel()
        noticeTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            notice = nil
        }
    }
}
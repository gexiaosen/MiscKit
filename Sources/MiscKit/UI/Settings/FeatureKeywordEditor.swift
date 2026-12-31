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
        MKButton(title: L10n.Features.Keywords.clear, symbol: "trash",
                 kind: .text, destructive: true) { clearCustom() }
            .help(L10n.Features.Keywords.clear)
    }

    private var canAdd: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var addRow: some View {
        MKTextField(text: $draft,
                    placeholder: L10n.Features.Keywords.placeholder,
                    label: L10n.Features.Keywords.placeholder,
                    showsError: errorMessage != nil,
                    onSubmit: addKeyword) {
            MKButton(symbol: "plus", label: L10n.Features.Keywords.add) {
                addKeyword()
            }
            .disabled(!canAdd)
        }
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

import MiscKitCore
import SwiftUI

/// JSON 工作区：左输入右结果，模式胶囊切格式化 / 压缩 / 转义 / 去转义 / 转 TS。
/// 固定高度与色典一致（448），整个流程留在同一个面板里，不弹新窗口。
struct JsonPane: View {
    static let contentHeight: CGFloat = 448

    private enum Gauge {
        static let header: CGFloat = 26
        static let footer: CGFloat = 18
        static let editor: CGFloat = 356
    }

    let seed: String

    @Environment(\.appLanguage) private var appLanguage
    @Environment(\.colorScheme) private var scheme
    @State private var model = JSONWorkspaceModel()
    @State private var notice: String?
    @State private var noticeTask: Task<Void, Never>?
    @FocusState private var inputFocused: Bool

    init(seed: String = "") {
        self.seed = seed
    }

    var body: some View {
        let _ = appLanguage
        VStack(alignment: .leading, spacing: Layout.Spacing.m) {
            header
                .frame(height: Gauge.header)
            HStack(alignment: .top, spacing: Layout.Spacing.m) {
                inputColumn
                outputColumn
            }
            .frame(height: Gauge.editor)
            footer
                .frame(height: Gauge.footer)
        }
        .padding(.horizontal, Layout.Metric.barTextInset)
        .padding(.vertical, Layout.Spacing.m)
        .frame(height: Self.contentHeight, alignment: .top)
        .onAppear {
            if seed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                model.reset()
            } else {
                model.load(seed: seed)
            }
            inputFocused = true
        }
        .onDisappear {
            noticeTask?.cancel()
        }
    }

    // MARK: - 头部

    private var header: some View {
        HStack(spacing: Layout.Spacing.s) {
            ChipGroup(items: JSONToolkit.Mode.allCases,
                      title: modeTitle,
                      isOn: { $0 == model.mode },
                      action: { model.setMode($0) })
            Spacer(minLength: Layout.Spacing.s)
            PanelTextButton(title: L10n.Common.clear, enabled: !model.isEmptyInput) {
                model.reset()
                inputFocused = true
            }
            PanelTextButton(title: L10n.JSON.copy, enabled: model.canCopy) {
                copyResult()
            }
        }
    }

    private func modeTitle(_ mode: JSONToolkit.Mode) -> String {
        switch mode {
        case .format: return L10n.JSON.Mode.format
        case .minify: return L10n.JSON.Mode.minify
        case .escape: return L10n.JSON.Mode.escape
        case .unescape: return L10n.JSON.Mode.unescape
        case .typescript: return L10n.JSON.Mode.typescript
        }
    }

    // MARK: - 两栏

    private var inputColumn: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius, style: .continuous)
                .fill(Theme.editWell(for: scheme))
            TextEditor(text: Binding(get: { model.input }, set: { model.setInput($0) }))
                .font(Type.mono(.body))
                .foregroundStyle(Theme.rowText)
                .scrollContentBackground(.hidden)
                .padding(Layout.Spacing.s)
                .focused($inputFocused)
            if model.input.isEmpty {
                Text(L10n.JSON.inputPlaceholder)
                    .font(Type.mono(.body))
                    .foregroundStyle(Theme.searchHint)
                    .padding(.horizontal, Layout.Spacing.m + 1)
                    .padding(.vertical, Layout.Spacing.s + 1)
                    .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 0.5)
        }
    }

    private var outputColumn: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius, style: .continuous)
                .fill(Theme.contentWell(for: scheme))
            ScrollView {
                Group {
                    if !model.isEmptyInput, let error = model.result.error {
                        Text(L10n.JSON.errorAt(line: error.line, column: error.column,
                                               error.localizedDescription))
                            .font(Type.mono(.body))
                            .foregroundStyle(Theme.errorText)
                            .textSelection(.enabled)
                    } else if let output = model.output {
                        Text(output)
                            .font(Type.mono(.body))
                            .foregroundStyle(Theme.rowText)
                            .textSelection(.enabled)
                    } else {
                        Text(L10n.JSON.outputPlaceholder)
                            .font(Type.mono(.body))
                            .foregroundStyle(Theme.searchHint)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(Layout.Spacing.s + 2)
            }
            .scrollIndicators(.automatic)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 0.5)
        }
    }

    private var footer: some View {
        HStack(spacing: Layout.Spacing.s) {
            if !model.isEmptyInput, let output = model.output {
                Text(L10n.JSON.stats(chars: output.count, lines: lineCount(output)))
                    .font(Type.meta)
                    .foregroundStyle(Theme.textBody)
            }
            Spacer(minLength: 0)
            if let notice {
                Text(notice)
                    .font(Type.meta.weight(.medium))
                    .foregroundStyle(Theme.successText)
                    .transition(.opacity)
            }
        }
    }

    private func lineCount(_ text: String) -> Int {
        text.reduce(1) { $0 + ($1 == "\n" ? 1 : 0) }
    }

    private func copyResult() {
        guard model.copyResult() else { return }
        notice = L10n.JSON.copied
        noticeTask?.cancel()
        noticeTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            notice = nil
        }
    }
}
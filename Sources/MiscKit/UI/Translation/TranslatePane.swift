import AppKit
import MiscKitCore
import SwiftUI

/// 翻译工作区：左原文右译文，顶行选源/目标语言并交换；整个流程留在同一个玻璃面板里。
struct TranslatePane: View {
    static let contentHeight: CGFloat = 448

    private enum Gauge {
        static let header: CGFloat = 26
        static let body: CGFloat = 356
        static let footer: CGFloat = 18
    }

    let model: TranslatePageModel
    let seed: String

    @Environment(\.appLanguage) private var appLanguage
    @Environment(\.colorScheme) private var scheme
    @State private var notice: String?
    @State private var noticeTask: Task<Void, Never>?
    @FocusState private var inputFocused: Bool

    var body: some View {
        let _ = appLanguage
        let resolved = appLanguage.resolved
        VStack(alignment: .leading, spacing: Layout.Spacing.m) {
            header(resolved)
                .frame(height: Gauge.header)
            HStack(alignment: .top, spacing: Layout.Spacing.m) {
                inputColumn(resolved)
                outputColumn(resolved)
            }
            .frame(height: Gauge.body)
            footer(resolved)
                .frame(height: Gauge.footer)
        }
        .padding(.horizontal, Layout.Metric.barTextInset)
        .padding(.vertical, Layout.Spacing.m)
        .frame(height: Self.contentHeight, alignment: .top)
        .onAppear {
            model.load(seed: seed, uiLanguage: resolved)
            inputFocused = true
            Task { await model.loadSupportedLanguages(uiLanguage: resolved) }
        }
        .onDisappear {
            noticeTask?.cancel()
        }
        .onChange(of: model.copyTick) { _, _ in
            showCopiedNotice()
        }
        .onChange(of: TranslationModelStore.shared.isInstalled) { _, installed in
            if installed, model.isModelMissing {
                model.retry(uiLanguage: resolved)
            }
        }
    }

    // MARK: - 头部

    private func header(_ resolved: ResolvedLanguage) -> some View {
        HStack(spacing: Layout.Spacing.s) {
            sourceMenu(resolved)
            TranslationIconButton(symbol: "arrow.left.arrow.right",
                                  label: L10n.Translation.swap,
                                  enabled: model.canSwap) {
                model.swap(uiLanguage: resolved)
            }
            targetMenu(resolved)
            Spacer(minLength: Layout.Spacing.s)
            PanelTextButton(title: L10n.Common.clear,
                            enabled: !TranslationTextGate.trimmed(model.sourceText).isEmpty) {
                model.clear(uiLanguage: resolved)
                inputFocused = true
            }
            PanelTextButton(title: L10n.Translation.copyTranslation, enabled: model.canCopy) {
                _ = model.copyResult()
            }
        }
    }

    private func sourceMenu(_ resolved: ResolvedLanguage) -> some View {
        Menu {
            Button {
                model.setSourceSelection(nil, uiLanguage: resolved)
            } label: {
                if model.sourceSelection == nil {
                    Label(L10n.Translation.Language.autoDetect, systemImage: "checkmark")
                } else {
                    Text(L10n.Translation.Language.autoDetect)
                }
            }
            Divider()
            ForEach(model.options(uiLanguage: resolved)) { option in
                Button {
                    model.setSourceSelection(option.id, uiLanguage: resolved)
                } label: {
                    if model.sourceSelection == option.id {
                        Label(option.name, systemImage: "checkmark")
                    } else {
                        Text(option.name)
                    }
                }
            }
        } label: {
            LanguageMenuLabel(title: sourceTitle(resolved))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(L10n.Translation.sourceLanguage)
    }

    private func targetMenu(_ resolved: ResolvedLanguage) -> some View {
        Menu {
            ForEach(model.options(uiLanguage: resolved)) { option in
                Button {
                    model.setTarget(option.id, uiLanguage: resolved)
                } label: {
                    if model.targetIdentifier == option.id {
                        Label(option.name, systemImage: "checkmark")
                    } else {
                        Text(option.name)
                    }
                }
            }
        } label: {
            LanguageMenuLabel(title: targetTitle(resolved))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(L10n.Translation.targetLanguage)
    }

    private func sourceTitle(_ resolved: ResolvedLanguage) -> String {
        guard let selection = model.sourceSelection else {
            return L10n.Translation.Language.autoDetect
        }
        return TranslationLanguageRules.displayName(for: selection, language: resolved)
    }

    private func targetTitle(_ resolved: ResolvedLanguage) -> String {
        TranslationLanguageRules.displayName(for: model.targetIdentifier, language: resolved)
    }

    // MARK: - 两栏

    private func inputColumn(_ resolved: ResolvedLanguage) -> some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius, style: .continuous)
                .fill(Theme.editWell(for: scheme))
            TextEditor(text: Binding(
                get: { model.sourceText },
                set: { model.setSourceText($0, uiLanguage: resolved) }
            ))
            .font(Type.body)
            .foregroundStyle(Theme.rowText)
            .scrollContentBackground(.hidden)
            .padding(Layout.Spacing.s)
            .focused($inputFocused)
            if model.sourceText.isEmpty {
                inputPlaceholder
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 0.5)
        }
    }

    /// 输入法组合阶段 `sourceText` 仍是空串，但字段编辑器里已有 marked text；
    /// 跟着字段编辑器的组合态隐藏占位词，避免占位文字从拼音后面露出来。
    @ViewBuilder
    private var inputPlaceholder: some View {
        if inputFocused {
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
        Text(L10n.Translation.sourcePlaceholder)
            .font(Type.body)
            .foregroundStyle(Theme.searchHint)
            .padding(.horizontal, Layout.Spacing.m + 1)
            .padding(.vertical, Layout.Spacing.s + 1)
            .allowsHitTesting(false)
    }

    private var isComposingText: Bool {
        (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() ?? false
    }

    private func outputColumn(_ resolved: ResolvedLanguage) -> some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius, style: .continuous)
                .fill(Theme.contentWell(for: scheme))
            if showsModelGuide {
                modelDownloadGuide
            } else if let readable = readableOutput {
                TranslationOutputView(text: readable.text, isStreaming: readable.isStreaming)
            } else {
                outputStateBody(resolved)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.horizontal, TranslationOutputMetrics.horizontalInset)
                    .padding(.vertical, TranslationOutputMetrics.verticalInset)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            RoundedRectangle(cornerRadius: Layout.Metric.innerCornerRadius, style: .continuous)
                .strokeBorder(Theme.hairline, lineWidth: 0.5)
        }
    }

    private var readableOutput: (text: String, isStreaming: Bool)? {
        switch model.phase {
        case .loading:
            return model.streamingText.isEmpty ? nil : (model.streamingText, true)
        case .success(let outcome):
            return (outcome.translatedText, false)
        default:
            return nil
        }
    }

    @ViewBuilder
    private func outputStateBody(_ resolved: ResolvedLanguage) -> some View {
        switch model.phase {
        case .idle:
            Text(L10n.Translation.outputPlaceholder)
                .font(Type.body)
                .foregroundStyle(Theme.searchHint)
        case .loading:
            HStack(alignment: .firstTextBaseline, spacing: Layout.Spacing.s) {
                ProgressView()
                    .controlSize(.small)
                Text(model.loadingText)
                    .font(Type.body)
                    .foregroundStyle(Theme.textBody)
            }
        case .success:
            EmptyView()
        case .failure(.modelNotInstalled):
            EmptyView()
        case .failure(let kind):
            VStack(alignment: .leading, spacing: Layout.Spacing.s) {
                HStack(alignment: .top, spacing: Layout.Spacing.s) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(Type.label)
                        .foregroundStyle(Theme.errorText)
                    Text(L10n.Translation.failureMessage(kind))
                        .font(Type.body)
                        .foregroundStyle(Theme.errorText)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                }
                MKButton(title: L10n.Translation.retry,
                         symbol: "arrow.clockwise",
                         kind: .text) {
                    model.retry(uiLanguage: resolved)
                }
            }
        }
    }

    private var needsModelDownload: Bool {
        if model.isModelMissing { return true }
        return TranslationService.shared.engine == .localModel && !TranslationModelStore.shared.isInstalled
    }

    private var showsModelGuide: Bool {
        guard needsModelDownload else { return false }
        switch model.phase {
        case .idle, .failure(.modelNotInstalled): return true
        default: return false
        }
    }

    private var modelDownloadGuide: some View {
        VStack(spacing: Layout.Spacing.m) {
            Image(systemName: "character.bubble")
                .font(Type.display)
                .foregroundStyle(Theme.secondaryText)
                .accessibilityHidden(true)
            VStack(spacing: Layout.Spacing.xs + 2) {
                Text(L10n.Translation.Model.notInstalledTitle)
                    .font(Type.body.weight(.semibold))
                    .foregroundStyle(Theme.rowText)
                Text(L10n.Translation.Model.notInstalledBody(
                    TranslationModelSpec.current.displayName,
                    TranslationByteFormat.string(TranslationModelSpec.current.downloadBytes)))
                    .font(Type.meta)
                    .foregroundStyle(Theme.textBody)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            MKButton(title: L10n.Translation.Model.openSettings,
                     symbol: "arrow.down",
                     kind: .primary) {
                SettingsRoute.shared.openFeature(.translate)
            }
        }
        .frame(maxWidth: 280)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(Layout.Spacing.l)
    }

    // MARK: - 底部

    private func footer(_ resolved: ResolvedLanguage) -> some View {
        HStack(spacing: Layout.Spacing.s) {
            if case .loading = model.phase {
                HStack(spacing: 5) {
                    ProgressView()
                        .controlSize(.mini)
                    Text(model.loadingText)
                        .font(Type.meta)
                        .foregroundStyle(Theme.textBody)
                        .lineLimit(1)
                }
            } else if let outcome = model.successOutcome {
                Text(L10n.Translation.direction(
                    TranslationLanguageRules.displayName(for: outcome.sourceIdentifier, language: resolved),
                    TranslationLanguageRules.displayName(for: outcome.targetIdentifier, language: resolved)))
                    .font(Type.meta)
                    .foregroundStyle(Theme.textBody)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if let notice {
                Text(notice)
                    .font(Type.meta.weight(.medium))
                    .foregroundStyle(Theme.successText)
                    .transition(.opacity)
            } else if model.characterCount > 0 {
                Text("\(model.characterCount) / \(TranslationLimits.maxCharacters)")
                    .font(Type.meta.monospacedDigit())
                    .foregroundStyle(model.isOverLimit ? Theme.errorText : Theme.textBody)
            }
        }
    }

    private func showCopiedNotice() {
        notice = L10n.Translation.copied
        noticeTask?.cancel()
        noticeTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            notice = nil
        }
    }
}

/// 语言下拉标签：轻量胶囊底 + 细描边，悬浮时提亮，和头部工具条保持同一高度。
private struct LanguageMenuLabel: View {
    let title: String

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 5) {
            Text(title)
                .font(Type.label.weight(.medium))
                .foregroundStyle(Theme.rowText)
                .lineLimit(1)
            Image(systemName: "chevron.up.chevron.down")
                .font(Type.micro.weight(.semibold))
                .foregroundStyle(Theme.textBody)
        }
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(hovering ? Theme.controlHoverFill : Theme.chipFill,
                    in: RoundedRectangle(cornerRadius: Layout.Metric.segmentedTrackCornerRadius,
                                         style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Layout.Metric.segmentedTrackCornerRadius,
                             style: .continuous)
                .strokeBorder(Theme.hairline.opacity(0.6), lineWidth: 0.5)
        }
        .contentShape(RoundedRectangle(cornerRadius: Layout.Metric.segmentedTrackCornerRadius,
                                       style: .continuous))
        .onHover { hovering = $0 }
        .animation(TranslationMotion.animation(Layout.Motion.hoverFeedback), value: hovering)
    }
}

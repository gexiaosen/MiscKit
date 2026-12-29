import Foundation
import MiscKitCore
import Observation

/// 剪贴板自动翻译的状态机：一条源文本对应一个阶段，结果行直接由它生成。
@MainActor
@Observable
final class ClipboardTranslationModel {
    enum Phase: Equatable {
        case idle
        case loading
        case success(TranslationOutcome)
        case failure(TranslationFailureKind)
    }

    private(set) var source: String?
    private(set) var phase: Phase = .idle
    @ObservationIgnored private var task: Task<Void, Never>?

    static func key(for source: String) -> String {
        "translate:inline:\(TranslationTextGate.stableKey(source))"
    }

    var rowKey: String? {
        source.map { Self.key(for: $0) }
    }

    func start(text: String, uiLanguage: ResolvedLanguage) {
        let trimmed = TranslationTextGate.trimmed(text)
        guard !trimmed.isEmpty else {
            reset()
            return
        }
        guard TranslationPlatform.isAvailable else {
            source = trimmed
            phase = .failure(.unsupportedOS)
            return
        }
        if source == trimmed {
            switch phase {
            case .loading, .success:
                return
            case .idle, .failure:
                break
            }
        }
        task?.cancel()
        source = trimmed
        phase = .loading
        let detected = TranslationTextGate.detectLanguageIdentifier(trimmed)
        let targetID = TranslationLanguageRules.defaultTargetIdentifier(for: detected,
                                                                         uiLanguage: uiLanguage)
        let target = Locale.Language(identifier: targetID)
        task = Task { @MainActor [weak self] in
            do {
                let outcome = try await TranslationService.shared.translate(
                    text: trimmed, source: nil, target: target)
                guard let self, !Task.isCancelled, self.source == trimmed else { return }
                self.phase = .success(outcome)
            } catch is CancellationError {
                // 被新请求顶掉：状态由新请求接管。
            } catch let failure as TranslationFailure {
                guard let self, !Task.isCancelled, self.source == trimmed else { return }
                self.phase = .failure(failure.kind)
            } catch {
                guard let self, !Task.isCancelled, self.source == trimmed else { return }
                self.phase = .failure(.failed)
            }
        }
    }

    func reset() {
        task?.cancel()
        task = nil
        source = nil
        phase = .idle
    }

    func source(forKey key: String) -> String? {
        guard rowKey == key else { return nil }
        return source
    }

    /// 启动器里的剪贴板译文行：加载 / 成功 / 失败共用同一 key，避免行重播动画。
    func row(uiLanguage: ResolvedLanguage) -> ToolResult? {
        guard let source, !source.isEmpty else { return nil }
        let key = Self.key(for: source)
        let preview = TranslationTextGate.preview(source)
        let openAction = ToolAction.openTranslate(source: source, target: nil)
        switch phase {
        case .idle:
            return nil
        case .loading:
            return makeRow(title: preview,
                           subtitle: L10n.Translation.translating,
                           action: openAction,
                           detail: nil,
                           key: key)
        case .success(let outcome):
            let sourceName = TranslationLanguageRules.displayName(for: outcome.sourceIdentifier,
                                                                  language: uiLanguage)
            let targetName = TranslationLanguageRules.displayName(for: outcome.targetIdentifier,
                                                                  language: uiLanguage)
            return makeRow(title: preview,
                           subtitle: L10n.Translation.direction(sourceName, targetName),
                           action: .copyAndDismiss(outcome.translatedText),
                           detail: TranslationTextGate.inlineDetail(outcome.translatedText),
                           key: key)
        case .failure(let kind):
            return makeRow(title: preview,
                           subtitle: L10n.Translation.failed,
                           action: openAction,
                           detail: L10n.Translation.failureMessage(kind),
                           key: key)
        }
    }

    private func makeRow(title: String, subtitle: String, action: ToolAction,
                         detail: String?, key: String) -> ToolResult {
        ToolResult(toolID: .translate,
                   title: title,
                   subtitle: subtitle,
                   symbol: "character.bubble",
                   score: TranslationLimits.inlineRowScore,
                   action: action,
                   source: L10n.Tools.Translate.title,
                   highlight: "",
                   sortPriority: TranslationLimits.inlineRowSortPriority,
                   key: key,
                   detail: detail)
    }
}
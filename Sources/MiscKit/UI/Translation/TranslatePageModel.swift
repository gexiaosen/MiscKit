import Foundation
import MiscKitCore
import Observation

struct TranslationLanguageOption: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
}

/// 翻译页状态：原文、源/目标语言、防抖自动翻译、交换与复制。
@MainActor
@Observable
final class TranslatePageModel {
    enum Phase: Equatable {
        case idle
        case loading
        case success(TranslationOutcome)
        case failure(TranslationFailureKind)
    }

    var sourceText: String = ""
    private(set) var sourceSelection: String?
    private(set) var targetIdentifier: String = "en"
    private(set) var phase: Phase = .idle
    private(set) var streamingText: String = ""
    private(set) var supportedLanguageIdentifiers: [String] = ["zh", "en"]
    private(set) var copyTick = 0
    @ObservationIgnored private var targetIsManual = false
    @ObservationIgnored private var didLoadSeed = false
    @ObservationIgnored private var didLoadSupported = false
    @ObservationIgnored private var debounceTask: Task<Void, Never>?
    @ObservationIgnored private var requestTask: Task<Void, Never>?

    var outputText: String? {
        if case .success(let outcome) = phase { return outcome.translatedText }
        return nil
    }

    var successOutcome: TranslationOutcome? {
        if case .success(let outcome) = phase { return outcome }
        return nil
    }

    var canCopy: Bool { !(outputText ?? "").isEmpty }

    var canSwap: Bool { successOutcome != nil }

    var characterCount: Int { TranslationTextGate.characterCount(sourceText) }

    var loadingText: String {
        if TranslationService.shared.engine == .localModel && !LocalModelRuntime.shared.isLoaded {
            return L10n.Translation.loadingModel
        }
        return L10n.Translation.translating
    }

    var isModelMissing: Bool {
        if case .failure(.modelNotInstalled) = phase { return true }
        return false
    }

    var isOverLimit: Bool { TranslationTextGate.exceedsLimit(sourceText) }

    func options(uiLanguage: ResolvedLanguage) -> [TranslationLanguageOption] {
        supportedLanguageIdentifiers.map { identifier in
            TranslationLanguageOption(
                id: identifier,
                name: TranslationLanguageRules.displayName(for: identifier, language: uiLanguage))
        }
        .sorted { lhs, rhs in
            let l = Self.sortRank(lhs.id)
            let r = Self.sortRank(rhs.id)
            if l != r { return l < r }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    private static func sortRank(_ identifier: String) -> Int {
        switch identifier {
        case "zh": return 0
        case "en": return 1
        default: return 2
        }
    }

    func load(seed: String, uiLanguage: ResolvedLanguage) {
        guard !didLoadSeed else { return }
        didLoadSeed = true
        let trimmed = TranslationTextGate.trimmed(seed)
        if !trimmed.isEmpty {
            sourceText = trimmed
            schedule(uiLanguage: uiLanguage, immediate: true)
        } else {
            syncDefaultTarget(uiLanguage: uiLanguage, sourceHint: nil)
        }
    }

    func loadSupportedLanguages(uiLanguage: ResolvedLanguage) async {
        guard !didLoadSupported else { return }
        didLoadSupported = true
        let identifiers = await TranslationService.shared.supportedLanguageIdentifiers()
        guard !identifiers.isEmpty else { return }
        supportedLanguageIdentifiers = identifiers
        if !identifiers.contains(targetIdentifier) {
            targetIsManual = false
            syncDefaultTarget(uiLanguage: uiLanguage, sourceHint: effectiveSourceHint())
        } else if !targetIsManual {
            syncDefaultTarget(uiLanguage: uiLanguage, sourceHint: effectiveSourceHint())
        }
    }

    func setSourceText(_ text: String, uiLanguage: ResolvedLanguage) {
        guard text != sourceText else { return }
        sourceText = text
        schedule(uiLanguage: uiLanguage, immediate: false)
    }

    func setSourceSelection(_ identifier: String?, uiLanguage: ResolvedLanguage) {
        guard identifier != sourceSelection else { return }
        sourceSelection = identifier
        schedule(uiLanguage: uiLanguage, immediate: true)
    }

    func setTarget(_ identifier: String, uiLanguage: ResolvedLanguage) {
        guard identifier != targetIdentifier else { return }
        targetIdentifier = identifier
        targetIsManual = true
        schedule(uiLanguage: uiLanguage, immediate: true)
    }

    func swap(uiLanguage: ResolvedLanguage) {
        guard let outcome = successOutcome else { return }
        let oldTarget = targetIdentifier
        sourceText = outcome.translatedText
        sourceSelection = oldTarget
        targetIdentifier = outcome.sourceIdentifier
        targetIsManual = true
        schedule(uiLanguage: uiLanguage, immediate: true)
    }

    func clear(uiLanguage: ResolvedLanguage) {
        debounceTask?.cancel()
        requestTask?.cancel()
        debounceTask = nil
        requestTask = nil
        sourceText = ""
        sourceSelection = nil
        targetIsManual = false
        syncDefaultTarget(uiLanguage: uiLanguage, sourceHint: nil)
        phase = .idle
        streamingText = ""
    }

    func retry(uiLanguage: ResolvedLanguage) {
        schedule(uiLanguage: uiLanguage, immediate: true)
    }

    @discardableResult
    func copyResult() -> Bool {
        guard let outputText, !outputText.isEmpty else { return false }
        guard ClipboardGuard.shared.write(outputText) else { return false }
        copyTick += 1
        return true
    }

    /// 退出翻译页时清空；下次进来是一张干净的新页。
    func reset() {
        debounceTask?.cancel()
        requestTask?.cancel()
        debounceTask = nil
        requestTask = nil
        sourceText = ""
        sourceSelection = nil
        targetIdentifier = "en"
        phase = .idle
        streamingText = ""
        targetIsManual = false
        didLoadSeed = false
        didLoadSupported = false
        supportedLanguageIdentifiers = ["zh", "en"]
        copyTick = 0
    }

    private func effectiveSourceHint() -> String? {
        if let sourceSelection { return sourceSelection }
        let trimmed = TranslationTextGate.trimmed(sourceText)
        guard !trimmed.isEmpty else { return nil }
        return TranslationTextGate.detectLanguageIdentifier(trimmed)
    }

    private func syncDefaultTarget(uiLanguage: ResolvedLanguage, sourceHint: String?) {
        guard !targetIsManual else { return }
        let next = TranslationLanguageRules.defaultTargetIdentifier(for: sourceHint,
                                                                   uiLanguage: uiLanguage)
        targetIdentifier = next
    }

    private func schedule(uiLanguage: ResolvedLanguage, immediate: Bool) {
        debounceTask?.cancel()
        requestTask?.cancel()
        debounceTask = nil
        requestTask = nil

        let trimmed = TranslationTextGate.trimmed(sourceText)
        let hint = effectiveSourceHint()
        syncDefaultTarget(uiLanguage: uiLanguage, sourceHint: hint)

        streamingText = ""
        guard TranslationPlatform.isAvailable else {
            phase = .failure(.unsupportedOS)
            return
        }
        guard !trimmed.isEmpty else {
            phase = .idle
            return
        }
        guard !TranslationTextGate.exceedsLimit(trimmed) else {
            phase = .failure(.textTooLong)
            return
        }
        if let sourceSelection,
           TranslationLanguageRules.sameLanguage(sourceSelection, targetIdentifier) {
            phase = .failure(.sameLanguage)
            return
        }
        switch TranslationService.shared.engine {
        case .localModel:
            guard TranslationModelStore.shared.isInstalled else {
                phase = .failure(.modelNotInstalled)
                return
            }
        case .system:
            guard TranslationPlatform.supportsSystemTranslation else {
                phase = .failure(.unsupportedOS)
                return
            }
        }

        let targetID = targetIdentifier
        let sourceLocale = sourceSelection.map { Locale.Language(identifier: $0) }
        let targetLocale = Locale.Language(identifier: targetID)
        phase = .loading

        let delay = immediate ? 0 : TranslationLimits.debounceMilliseconds
        debounceTask = Task { @MainActor [weak self] in
            if delay > 0 {
                try? await Task.sleep(for: .milliseconds(delay))
                guard !Task.isCancelled else { return }
            }
            guard let self else { return }
            let task = Task { @MainActor [weak self] in
                do {
                    let outcome = try await TranslationService.shared.translate(
                        text: trimmed, source: sourceLocale, target: targetLocale
                    ) { [weak self] chunk in
                        guard let self, !Task.isCancelled else { return }
                        guard TranslationTextGate.trimmed(self.sourceText) == trimmed,
                              self.targetIdentifier == targetID else { return }
                        self.streamingText += chunk
                    }
                    guard let self, !Task.isCancelled else { return }
                    guard TranslationTextGate.trimmed(self.sourceText) == trimmed,
                          self.targetIdentifier == targetID else { return }
                    self.streamingText = ""
                    self.phase = .success(outcome)
                } catch is CancellationError {
                    // 新输入顶掉了旧请求。
                } catch let failure as TranslationFailure {
                    guard let self, !Task.isCancelled else { return }
                    guard TranslationTextGate.trimmed(self.sourceText) == trimmed,
                          self.targetIdentifier == targetID else { return }
                    self.streamingText = ""
                    self.phase = .failure(failure.kind)
                } catch {
                    guard let self, !Task.isCancelled else { return }
                    guard TranslationTextGate.trimmed(self.sourceText) == trimmed,
                          self.targetIdentifier == targetID else { return }
                    self.streamingText = ""
                    self.phase = .failure(.failed)
                }
            }
            self.requestTask = task
        }
    }
}
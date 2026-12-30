import Foundation
import MiscKitCore
import Observation
import SwiftUI
@preconcurrency import Translation

/// 一次翻译请求的描述：全部是 Foundation 类型，让 macOS 14 也能编译持有；
/// 真正接触 Translation 框架的只有 `@available(macOS 15)` 的助手与桥接视图。
struct TranslationRequestDescriptor: Equatable, Sendable {
    let id: Int
    let text: String
    let source: Locale.Language?
    let target: Locale.Language
}

/// 翻译请求的唯一入口：按设置把请求交给本地离线模型或系统 Translation 框架。
@MainActor
@Observable
final class TranslationService {
    static let shared = TranslationService()

    private(set) var activeRequest: TranslationRequestDescriptor?

    @ObservationIgnored private var pending: Pending?
    @ObservationIgnored private var nextID = 0

    private struct Pending {
        let id: Int
        let text: String
        let source: Locale.Language?
        let target: Locale.Language
        let continuation: CheckedContinuation<TranslationOutcome, Error>
    }

    private init() {}

    var engine: TranslationEngineKind {
        TranslationEngineKind.effective(for: TranslationPreferences.shared.engine)
    }

    /// 自动翻译（剪贴板译文行）是否具备直接出结果的条件；本地引擎需要模型已下载。
    var isReadyForAutomaticTranslation: Bool {
        switch engine {
        case .localModel:
            return TranslationPlatform.supportsLocalModel && TranslationModelStore.shared.isInstalled
        case .system:
            return TranslationPlatform.supportsSystemTranslation
        }
    }

    /// 支持的语言：本地模型使用内置语言表，系统翻译向 LanguageAvailability 查询。
    func supportedLanguageIdentifiers() async -> [String] {
        switch engine {
        case .localModel:
            return TranslationModelRules.supportedLanguageIdentifiers
        case .system:
            guard #available(macOS 15.0, *) else { return [] }
            let languages = await LanguageAvailability().supportedLanguages
            var seen = Set<String>()
            var identifiers: [String] = []
            for language in languages {
                let id = language.minimalIdentifier
                let key: String
                if TranslationLanguageRules.isChinese(id) {
                    key = "zh:\(language.script?.identifier ?? id)"
                } else {
                    key = TranslationLanguageRules.languageCode(id) ?? id
                }
                guard seen.insert(key).inserted else { continue }
                identifiers.append(id)
            }
            return identifiers
        }
    }

    func translate(text: String, source: Locale.Language?,
                   target: Locale.Language,
                   onDelta: (@MainActor (String) -> Void)? = nil) async throws -> TranslationOutcome {
        let trimmed = TranslationTextGate.trimmed(text)
        guard !trimmed.isEmpty else { throw TranslationFailure(kind: .nothingToTranslate) }
        guard !TranslationTextGate.exceedsLimit(trimmed) else {
            throw TranslationFailure(kind: .textTooLong)
        }
        guard TranslationPlatform.isAvailable else { throw TranslationFailure(kind: .unsupportedOS) }
        if let sourceIdentifier = source?.minimalIdentifier,
           TranslationLanguageRules.sameLanguage(sourceIdentifier, target.minimalIdentifier) {
            throw TranslationFailure(kind: .sameLanguage)
        }
        try Task.checkCancellation()

        switch engine {
        case .localModel:
            return try await translateLocal(text: trimmed, source: source, target: target, onDelta: onDelta)
        case .system:
            return try await translateSystem(text: trimmed, source: source, target: target)
        }
    }

    private func translateLocal(text: String, source: Locale.Language?, target: Locale.Language,
                                onDelta: (@MainActor (String) -> Void)?) async throws -> TranslationOutcome {
        guard TranslationPlatform.supportsLocalModel else {
            throw TranslationFailure(kind: .unsupportedOS)
        }
        guard TranslationModelStore.shared.isInstalled else {
            throw TranslationFailure(kind: .modelNotInstalled)
        }
        return try await LocalModelRuntime.shared.translate(
            text: text,
            sourceIdentifier: source?.minimalIdentifier,
            targetIdentifier: target.minimalIdentifier,
            onDelta: onDelta)
    }

    private func translateSystem(text: String, source: Locale.Language?,
                                 target: Locale.Language) async throws -> TranslationOutcome {
        guard #available(macOS 15.0, *) else { throw TranslationFailure(kind: .unsupportedOS) }
        let availability = LanguageAvailability()
        let status: LanguageAvailability.Status
        if let source {
            status = await availability.status(from: source, to: target)
        } else {
            status = try await availability.status(for: text, to: target)
        }
        try Task.checkCancellation()
        switch status {
        case .unsupported:
            throw TranslationFailure(kind: .unsupportedPair)
        case .installed, .supported:
            break
        @unknown default:
            break
        }
        return try await enqueue(text: text, source: source, target: target)
    }

    @available(macOS 15.0, *)
    private func enqueue(text: String, source: Locale.Language?,
                         target: Locale.Language) async throws -> TranslationOutcome {
        cancelPending()
        let id = nextID
        nextID += 1
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<TranslationOutcome, Error>) in
                pending = Pending(id: id, text: text, source: source, target: target,
                                  continuation: continuation)
                activeRequest = TranslationRequestDescriptor(id: id, text: text,
                                                             source: source, target: target)
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancelPending(id: id) }
        }
    }

    private func cancelPending(id: Int? = nil) {
        guard let current = pending, id == nil || current.id == id else { return }
        pending = nil
        if activeRequest?.id == current.id { activeRequest = nil }
        current.continuation.resume(throwing: CancellationError())
    }

    @available(macOS 15.0, *)
    func run(session: TranslationSession, requestID: Int) async {
        guard let current = pending, current.id == requestID else { return }
        do {
            // 首次使用某种语言对时由系统弹出语言包下载确认；已安装时直接继续。
            try await session.prepareTranslation()
            let response = try await session.translate(current.text)
            finish(id: requestID, result: .success(TranslationOutcome(
                translatedText: response.targetText,
                sourceIdentifier: response.sourceLanguage.minimalIdentifier,
                targetIdentifier: response.targetLanguage.minimalIdentifier)))
        } catch {
            finish(id: requestID, result: .failure(failure(for: error)))
        }
    }

    private func finish(id: Int, result: Result<TranslationOutcome, Error>) {
        guard let current = pending, current.id == id else { return }
        pending = nil
        if activeRequest?.id == id { activeRequest = nil }
        switch result {
        case .success(let outcome):
            current.continuation.resume(returning: outcome)
        case .failure(let error):
            current.continuation.resume(throwing: error)
        }
    }

    private func failure(for error: Error) -> Error {
        if error is CancellationError { return CancellationError() }
        if let failure = error as? TranslationFailure { return failure }
        if #available(macOS 15.0, *) {
            if #available(macOS 26.0, *) {
                if TranslationError.alreadyCancelled ~= error { return CancellationError() }
                if TranslationError.notInstalled ~= error {
                    return TranslationFailure(kind: .notInstalled)
                }
            }
            if TranslationError.unsupportedLanguagePairing ~= error
                || TranslationError.unsupportedSourceLanguage ~= error
                || TranslationError.unsupportedTargetLanguage ~= error
                || TranslationError.unableToIdentifyLanguage ~= error {
                return TranslationFailure(kind: .unsupportedPair)
            }
            if TranslationError.nothingToTranslate ~= error {
                return TranslationFailure(kind: .nothingToTranslate)
            }
        }
        return TranslationFailure(kind: .failed)
    }
}

/// 把当前请求交给 SwiftUI 的 `.translationTask`：系统负责语言包下载提示与端侧翻译。
/// 视图以 `request.id` 作为身份，换请求时旧任务随旧视图取消，新视图立即接到新请求。
struct TranslationTaskHost: View {
    var body: some View {
        if #available(macOS 15.0, *) {
            TranslationTaskHost15()
        }
    }
}

@available(macOS 15.0, *)
private struct TranslationTaskHost15: View {
    private let service = TranslationService.shared

    var body: some View {
        if let request = service.activeRequest {
            Color.clear
                .frame(width: 0, height: 0)
                .translationTask(Self.configuration(for: request)) { session in
                    await service.run(session: session, requestID: request.id)
                }
                .id(request.id)
        }
    }

    private static func configuration(for request: TranslationRequestDescriptor) -> TranslationSession.Configuration {
        var configuration = TranslationSession.Configuration(source: request.source,
                                                             target: request.target)
        configuration.invalidate()
        return configuration
    }
}
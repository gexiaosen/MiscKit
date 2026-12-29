import AppKit
import Foundation
import MiscKitCore
import Observation

/// 本地翻译模型运行时：按需拉起独立的 llama.cpp helper 子进程，stdin/stdout 按行 JSON 通信。
/// 空闲 5 分钟、关闭翻译功能、删除模型或退出 App 时终止子进程释放内存，磁盘模型文件保留到用户手动删除。
@MainActor
@Observable
final class LocalModelRuntime {
    static let shared = LocalModelRuntime()

    private(set) var isLoaded = false
    private(set) var isBusy = false

    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var stdinHandle: FileHandle?
    @ObservationIgnored private var stdoutHandle: FileHandle?
    @ObservationIgnored private var readerTask: Task<Void, Never>?
    @ObservationIgnored private var idleTask: Task<Void, Never>?
    @ObservationIgnored private var nextID = 1
    @ObservationIgnored private var activeID: Int?
    @ObservationIgnored private var waiters: [Int: PendingRequest] = [:]
    @ObservationIgnored private var lastActivity = Date()

    private static let idleTimeout: TimeInterval = 5 * 60

    private struct PendingRequest {
        let continuation: CheckedContinuation<TranslationOutcome, Error>
        let sourceIdentifier: String
        let targetIdentifier: String
        let onDelta: (@MainActor (String) -> Void)?
        var accumulated: String = ""
    }

    private struct HelperEvent: Decodable {
        let type: String
        let id: Int?
        let text: String?
        let message: String?
    }

    private init() {
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.unload()
            }
        }
    }

    func translate(text: String, sourceIdentifier: String?,
                   targetIdentifier: String,
                   onDelta: (@MainActor (String) -> Void)? = nil) async throws -> TranslationOutcome {
        // 新请求顶掉旧请求：先让旧 helper 任务中止，再把新任务排进去。
        if activeID != nil {
            cancelActive()
        }
        try ensureProcess()

        let id = nextID
        nextID += 1
        let detectedSource = sourceIdentifier ?? TranslationTextGate.detectLanguageIdentifier(text) ?? targetIdentifier
        let source = detectedSource
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<TranslationOutcome, Error>) in
                waiters[id] = PendingRequest(continuation: continuation,
                                             sourceIdentifier: source,
                                             targetIdentifier: targetIdentifier,
                                             onDelta: onDelta)
                activeID = id
                isBusy = true
                lastActivity = Date()
                do {
                    try writeRequest(id: id, text: text, targetIdentifier: targetIdentifier)
                } catch {
                    waiters.removeValue(forKey: id)
                    activeID = nil
                    isBusy = false
                    continuation.resume(throwing: TranslationFailure(kind: .modelFailed))
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.cancel(id: id) }
        }
    }

    /// 立即结束 helper 进程，释放内存与 Metal 资源；磁盘上的模型文件不受影响。
    func unload() {
        idleTask?.cancel()
        idleTask = nil
        readerTask?.cancel()
        readerTask = nil
        stdoutHandle = nil
        if let stdinHandle {
            try? stdinHandle.close()
        }
        stdinHandle = nil
        let pending = waiters
        waiters.removeAll()
        activeID = nil
        isBusy = false
        isLoaded = false
        if let process {
            self.process = nil
            if process.isRunning {
                process.terminate()
            }
        }
        for (_, request) in pending {
            request.continuation.resume(throwing: CancellationError())
        }
    }

    // MARK: - 子进程

    private func ensureProcess() throws {
        if let process, process.isRunning { return }
        cleanupProcessReferences()
        let modelURL = TranslationModelStore.shared.modelURL
        guard FileManager.default.fileExists(atPath: modelURL.path) else {
            throw TranslationFailure(kind: .modelNotInstalled)
        }
        guard let helperURL = Self.helperURL else {
            throw TranslationFailure(kind: .modelFailed)
        }
        let process = Process()
        process.executableURL = helperURL
        process.arguments = ["--model", modelURL.path, "--threads", String(Self.threadCount())]
        let inputPipe = Pipe()
        let outputPipe = Pipe()
        process.standardInput = inputPipe
        process.standardOutput = outputPipe
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] exited in
            Task { @MainActor [weak self] in
                self?.processDidTerminate(exited)
            }
        }
        do {
            try process.run()
        } catch {
            throw TranslationFailure(kind: .modelFailed)
        }
        self.process = process
        stdinHandle = inputPipe.fileHandleForWriting
        let outputHandle = outputPipe.fileHandleForReading
        stdoutHandle = outputHandle
        lastActivity = Date()
        readerTask = Task { [weak self] in
            do {
                for try await line in outputHandle.bytes.lines {
                    if Task.isCancelled { break }
                    guard let self else { break }
                    self.handleLine(line)
                }
            } catch {}
            guard let self else { return }
            self.readerDidEnd(process: process)
        }
        startIdleMonitor()
    }

    private func writeRequest(id: Int, text: String, targetIdentifier: String) throws {
        guard let stdinHandle else { throw TranslationFailure(kind: .modelFailed) }
        let payload: [String: Any] = [
            "id": id,
            "prompt": TranslationModelRules.prompt(for: text, targetIdentifier: targetIdentifier),
            "max_tokens": TranslationModelRules.maxTokens(for: text),
        ]
        var data = try JSONSerialization.data(withJSONObject: payload, options: [])
        data.append(0x0A)
        try stdinHandle.write(contentsOf: data)
    }

    private func handleLine(_ line: String) {
        guard let data = line.data(using: .utf8),
              let event = try? JSONDecoder().decode(HelperEvent.self, from: data) else { return }
        switch event.type {
        case "ready":
            isLoaded = true
        case "delta":
            guard let id = event.id, let chunk = event.text, var request = waiters[id] else { return }
            request.accumulated += chunk
            waiters[id] = request
            request.onDelta?(chunk)
        case "done":
            guard let id = event.id, let request = waiters.removeValue(forKey: id) else { return }
            finishActive(id: id)
            let raw = request.accumulated.isEmpty ? (event.text ?? "") : request.accumulated
            let translated = TranslationModelRules.cleanedOutput(raw)
            if translated.isEmpty {
                request.continuation.resume(throwing: TranslationFailure(kind: .nothingToTranslate))
            } else {
                request.continuation.resume(returning: TranslationOutcome(
                    translatedText: translated,
                    sourceIdentifier: request.sourceIdentifier,
                    targetIdentifier: request.targetIdentifier))
            }
        case "cancelled":
            guard let id = event.id, let request = waiters.removeValue(forKey: id) else { return }
            finishActive(id: id)
            request.continuation.resume(throwing: CancellationError())
        case "error":
            guard let id = event.id, let request = waiters.removeValue(forKey: id) else {
                failAll(.modelFailed)
                return
            }
            finishActive(id: id)
            request.continuation.resume(throwing: TranslationFailure(kind: .modelFailed))
        case "fatal":
            failAll(.modelFailed)
            isLoaded = false
            stopHelperAfterFatal()
        default:
            break
        }
    }

    private func finishActive(id: Int) {
        if activeID == id {
            activeID = nil
            isBusy = false
            lastActivity = Date()
        }
    }

    private func cancelActive() {
        guard let id = activeID else { return }
        cancel(id: id)
    }

    private func cancel(id: Int) {
        guard let request = waiters.removeValue(forKey: id) else { return }
        request.continuation.resume(throwing: CancellationError())
        guard activeID == id else { return }
        activeID = nil
        isBusy = false
        lastActivity = Date()
        signalHelperCancel()
    }

    /// 通知 helper 中止当前生成；它会输出 cancelled 后继续读取下一条请求。
    private func signalHelperCancel() {
        guard let process else { return }
        _ = kill(process.processIdentifier, SIGUSR1)
    }

    private func readerDidEnd(process finished: Process) {
        guard self.process === finished else { return }
        let pending = waiters
        waiters.removeAll()
        activeID = nil
        isBusy = false
        isLoaded = false
        readerTask = nil
        stdoutHandle = nil
        stdinHandle = nil
        self.process = nil
        for (_, request) in pending {
            request.continuation.resume(throwing: TranslationFailure(kind: .modelFailed))
        }
    }

    private func processDidTerminate(_ exited: Process) {
        guard self.process === exited else { return }
        readerDidEnd(process: exited)
    }

    private func stopHelperAfterFatal() {
        waiters.removeAll()
        activeID = nil
        isBusy = false
        isLoaded = false
        readerTask?.cancel()
        readerTask = nil
        stdoutHandle = nil
        try? stdinHandle?.close()
        stdinHandle = nil
        if let process {
            self.process = nil
            if process.isRunning { process.terminate() }
        }
    }

    private func failAll(_ kind: TranslationFailureKind) {
        let pending = waiters
        waiters.removeAll()
        activeID = nil
        isBusy = false
        for (_, request) in pending {
            request.continuation.resume(throwing: TranslationFailure(kind: kind))
        }
    }

    private func cleanupProcessReferences() {
        readerTask?.cancel()
        readerTask = nil
        stdoutHandle = nil
        try? stdinHandle?.close()
        stdinHandle = nil
        process = nil
        isLoaded = false
        isBusy = false
        activeID = nil
    }

    // MARK: - 空闲释放

    private func startIdleMonitor() {
        idleTask?.cancel()
        idleTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                guard let self, !Task.isCancelled else { return }
                self.unloadIfIdle()
            }
        }
    }

    private func unloadIfIdle() {
        guard process != nil, activeID == nil else { return }
        if Date().timeIntervalSince(lastActivity) >= Self.idleTimeout {
            unload()
        }
    }

    // MARK: - 路径与线程

    private static var helperURL: URL? {
        let url = Bundle.main.bundleURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("Helpers", isDirectory: true)
            .appendingPathComponent("MiscKitTranslateHelper", isDirectory: false)
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    private static func threadCount() -> Int {
        let cores = ProcessInfo.processInfo.activeProcessorCount
        return max(2, min(8, cores - 2))
    }
}

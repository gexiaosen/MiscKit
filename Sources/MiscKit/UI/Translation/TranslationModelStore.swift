import CryptoKit
import Foundation
import MiscKitCore
import Observation

enum TranslationByteFormat {
    static func string(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        formatter.allowedUnits = [.useMB, .useGB]
        formatter.includesUnit = true
        formatter.isAdaptive = true
        return formatter.string(fromByteCount: bytes)
    }
}

/// 离线翻译模型的本地存储与下载：ModelScope 优先、Hugging Face 回退，支持 Range 断点续传和 SHA-256 校验。
@MainActor
@Observable
final class TranslationModelStore {
    static let shared = TranslationModelStore()

    enum Phase: Equatable {
        case notInstalled
        case downloading(received: Int64, total: Int64)
        case verifying
        case installed
        case failed(String)
    }

    private(set) var phase: Phase = .notInstalled
    @ObservationIgnored let model = TranslationModelSpec.current
    @ObservationIgnored private var downloader: ModelDownloader?
    @ObservationIgnored private var downloadToken = UUID()
    @ObservationIgnored private var verifyTask: Task<Void, Never>?

    private init() {
        if FileManager.default.fileExists(atPath: modelURL.path) {
            phase = .installed
        }
    }

    nonisolated static var modelsDirectory: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return support
            .appendingPathComponent("MiscKit", isDirectory: true)
            .appendingPathComponent("Models", isDirectory: true)
    }

    var modelURL: URL {
        Self.modelsDirectory.appendingPathComponent(model.fileName, isDirectory: false)
    }

    var partialURL: URL {
        modelURL.appendingPathExtension("part")
    }

    var isInstalled: Bool {
        if case .installed = phase { return true }
        return false
    }

    var isDownloading: Bool {
        if case .downloading = phase { return true }
        if case .verifying = phase { return true }
        return false
    }

    func refreshAvailability() {
        if isDownloading { return }
        let exists = FileManager.default.fileExists(atPath: modelURL.path)
        if exists { phase = .installed } else if phase == .installed { phase = .notInstalled }
    }

    func download() {
        if isDownloading { return }
        guard TranslationPlatform.supportsLocalModel else {
            phase = .failed(L10n.Translation.Engine.requiresAppleSilicon)
            return
        }
        let fileManager = FileManager.default
        let directory = modelURL.deletingLastPathComponent()
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            phase = .failed(L10n.Translation.Model.downloadFailed(error.localizedDescription))
            return
        }
        if fileManager.fileExists(atPath: modelURL.path) {
            phase = .installed
            return
        }
        if let values = try? directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let available = values.volumeAvailableCapacityForImportantUsage,
           available < TranslationModelSpec.requiredFreeDiskBytes {
            phase = .failed(L10n.Translation.Model.diskFull(
                TranslationByteFormat.string(TranslationModelSpec.requiredFreeDiskBytes)))
            return
        }
        startDownload(attempt: 0)
    }

    func cancelDownload() {
        guard isDownloading else { return }
        downloadToken = UUID()
        verifyTask?.cancel()
        verifyTask = nil
        downloader?.cancel()
        downloader = nil
        // 保留 .part 文件，下次下载从断点继续。
        phase = .notInstalled
    }

    func deleteModel() {
        downloadToken = UUID()
        downloader?.cancel()
        downloader = nil
        verifyTask?.cancel()
        verifyTask = nil
        LocalModelRuntime.shared.unload()
        try? FileManager.default.removeItem(at: modelURL)
        try? FileManager.default.removeItem(at: partialURL)
        phase = .notInstalled
    }

    private func startDownload(attempt: Int) {
        let urls = model.downloadURLs
        guard attempt < urls.count else {
            phase = .failed(L10n.Translation.Model.downloadFailed(""))
            return
        }
        let existing = fileSize(at: partialURL)
        let token = UUID()
        downloadToken = token
        phase = .downloading(received: existing, total: model.downloadBytes)
        let downloader = ModelDownloader(
            urlString: urls[attempt],
            partialURL: partialURL,
            existingBytes: existing,
            onProgress: { [weak self] received in
                Task { @MainActor [weak self] in
                    self?.handleProgress(received, token: token)
                }
            },
            onComplete: { [weak self] in
                Task { @MainActor [weak self] in
                    self?.handleDownloadComplete(token: token)
                }
            },
            onFailure: { [weak self] message in
                Task { @MainActor [weak self] in
                    self?.handleDownloadFailure(message, attempt: attempt, token: token)
                }
            })
        self.downloader = downloader
        downloader.start()
    }

    private func handleProgress(_ received: Int64, token: UUID) {
        guard token == downloadToken, case .downloading = phase else { return }
        phase = .downloading(received: min(received, model.downloadBytes), total: model.downloadBytes)
    }

    private func handleDownloadComplete(token: UUID) {
        guard token == downloadToken else { return }
        downloader = nil
        phase = .verifying
        let partURL = partialURL
        let finalURL = modelURL
        let expectedHash = model.sha256
        verifyTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                ModelVerifier.verifyAndInstall(partURL: partURL, finalURL: finalURL, expectedSHA256: expectedHash)
            }.value
            guard let self, !Task.isCancelled, token == self.downloadToken else { return }
            self.verifyTask = nil
            switch result {
            case .success:
                self.phase = .installed
            case .failure(let message):
                try? FileManager.default.removeItem(at: self.partialURL)
                self.phase = .failed(L10n.Translation.Model.downloadFailed(message))
            }
        }
    }

    private func handleDownloadFailure(_ message: String, attempt: Int, token: UUID) {
        guard token == downloadToken else { return }
        downloader = nil
        let next = attempt + 1
        if next < model.downloadURLs.count {
            startDownload(attempt: next)
        } else {
            phase = .failed(L10n.Translation.Model.downloadFailed(message))
        }
    }

    private func fileSize(at url: URL) -> Int64 {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? NSNumber else { return 0 }
        return size.int64Value
    }
}

private enum ModelVerifier {
    enum Outcome: Sendable {
        case success
        case failure(String)
    }

    static func verifyAndInstall(partURL: URL, finalURL: URL, expectedSHA256: String) -> Outcome {
        do {
            let handle = try FileHandle(forReadingFrom: partURL)
            defer { try? handle.close() }
            var hasher = SHA256()
            while let chunk = try handle.read(upToCount: 4 * 1024 * 1024), !chunk.isEmpty {
                hasher.update(data: chunk)
            }
            let digest = hasher.finalize().map { String(format: "%02x", $0) }.joined()
            guard digest == expectedSHA256.lowercased() else {
                return .failure(L10n.Translation.Model.checksumMismatch)
            }
            let fileManager = FileManager.default
            if fileManager.fileExists(atPath: finalURL.path) {
                try fileManager.removeItem(at: finalURL)
            }
            try fileManager.moveItem(at: partURL, to: finalURL)
            return .success
        } catch {
            return .failure(error.localizedDescription)
        }
    }
}

/// URLSession 下载代理：在后台队列写 `.part` 文件，把进度和完成事件回传给模型存储。
private final class ModelDownloader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let url: URL
    private let partialURL: URL
    private let existingBytes: Int64
    private let onProgress: (Int64) -> Void
    private let onComplete: () -> Void
    private let onFailure: (String) -> Void

    private var session: URLSession?
    private var task: URLSessionDataTask?
    private var fileHandle: FileHandle?
    private var received: Int64 = 0
    private var statusCode = 0
    private var finished = false
    private var lastReport = Date.distantPast

    init(urlString: String, partialURL: URL, existingBytes: Int64,
         onProgress: @escaping (Int64) -> Void,
         onComplete: @escaping () -> Void,
         onFailure: @escaping (String) -> Void) {
        self.url = URL(string: urlString)!
        self.partialURL = partialURL
        self.existingBytes = existingBytes
        self.onProgress = onProgress
        self.onComplete = onComplete
        self.onFailure = onFailure
        super.init()
    }

    func start() {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.timeoutInterval = 60
        if existingBytes > 0 {
            request.setValue("bytes=\(existingBytes)-", forHTTPHeaderField: "Range")
        }
        let configuration = URLSessionConfiguration.default
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.timeoutIntervalForRequest = 60
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        self.session = session
        let task = session.dataTask(with: request)
        self.task = task
        task.resume()
    }

    func cancel() {
        guard !finished else { return }
        finished = true
        task?.cancel()
        session?.invalidateAndCancel()
        try? fileHandle?.close()
        fileHandle = nil
    }

    private func finishSuccess() {
        guard !finished else { return }
        finished = true
        try? fileHandle?.close()
        fileHandle = nil
        session?.finishTasksAndInvalidate()
        session = nil
        task = nil
        onComplete()
    }

    private func finishFailure(_ message: String) {
        guard !finished else { return }
        finished = true
        try? fileHandle?.close()
        fileHandle = nil
        session?.invalidateAndCancel()
        session = nil
        task = nil
        onFailure(message)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive response: URLResponse,
                    completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard !finished else {
            completionHandler(.cancel)
            return
        }
        guard let http = response as? HTTPURLResponse else {
            completionHandler(.cancel)
            finishFailure("Invalid response")
            return
        }
        statusCode = http.statusCode
        do {
            let fileManager = FileManager.default
            if http.statusCode == 206 {
                if !fileManager.fileExists(atPath: partialURL.path) {
                    guard fileManager.createFile(atPath: partialURL.path, contents: nil) else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                }
                let handle = try FileHandle(forWritingTo: partialURL)
                try handle.seekToEnd()
                fileHandle = handle
                received = existingBytes
                completionHandler(.allow)
            } else if http.statusCode == 200 {
                if fileManager.fileExists(atPath: partialURL.path) {
                    let handle = try FileHandle(forWritingTo: partialURL)
                    try handle.truncate(atOffset: 0)
                    fileHandle = handle
                } else {
                    guard fileManager.createFile(atPath: partialURL.path, contents: nil) else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                    fileHandle = try FileHandle(forWritingTo: partialURL)
                }
                received = 0
                completionHandler(.allow)
            } else if http.statusCode == 416, existingBytes > 0 {
                completionHandler(.cancel)
                // 已有数据达到服务端范围上限，交给 SHA-256 校验判断是否有效。
                finishSuccess()
            } else {
                completionHandler(.cancel)
                finishFailure("HTTP \(http.statusCode)")
            }
        } catch {
            completionHandler(.cancel)
            finishFailure(error.localizedDescription)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard !finished, statusCode == 200 || statusCode == 206, let fileHandle else { return }
        do {
            try fileHandle.write(contentsOf: data)
            received += Int64(data.count)
            let now = Date()
            if now.timeIntervalSince(lastReport) >= 0.1 {
                lastReport = now
                onProgress(received)
            }
        } catch {
            task?.cancel()
            finishFailure(error.localizedDescription)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            finishFailure(error.localizedDescription)
        } else {
            finishSuccess()
        }
    }
}

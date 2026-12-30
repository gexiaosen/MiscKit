import Foundation
import Testing

@testable import MiscKitCore

/// 功能目录统一：旧目录 → Features/<id>/ 的一次性整目录迁移。
@Suite("功能目录迁移")
struct FeatureStorageMigrationTests {
    private func tempRoot() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("misckit-storage-migration-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try data.write(to: url)
    }

    @Test("整目录复制到 Features/<id>/：嵌套文件与内容一致，旧目录保留可回退")
    func migratesWholeDirectory() throws {
        let root = try tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let legacy = root.appendingPathComponent("OTP", isDirectory: true)
        try write(Data("accounts".utf8), to: legacy.appendingPathComponent("accounts.json"))
        try write(Data("settings".utf8), to: legacy.appendingPathComponent("settings.json"))
        try write(Data("backup".utf8), to: legacy.appendingPathComponent("Backups/otp-snapshot.mkbak"))
        let destination = root.appendingPathComponent("Features/otp", isDirectory: true)

        let resolved = FeatureStorage.migrateLegacyDirectoryIfNeeded(from: legacy, to: destination)

        #expect(resolved.standardizedFileURL == destination.standardizedFileURL)
        #expect(try Data(contentsOf: destination.appendingPathComponent("accounts.json")) == Data("accounts".utf8))
        #expect(try Data(contentsOf: destination.appendingPathComponent("settings.json")) == Data("settings".utf8))
        #expect(try Data(contentsOf: destination.appendingPathComponent("Backups/otp-snapshot.mkbak")) == Data("backup".utf8))
        // 旧目录保留原样，作为回退副本。
        #expect(try Data(contentsOf: legacy.appendingPathComponent("accounts.json")) == Data("accounts".utf8))
    }

    @Test("迁移幂等：目标已存在后不再被旧目录覆盖")
    func idempotentAndDoesNotOverwriteTarget() throws {
        let root = try tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let legacy = root.appendingPathComponent("GitHubStars", isDirectory: true)
        try write(Data("old-cache".utf8), to: legacy.appendingPathComponent("cache.json"))
        let destination = root.appendingPathComponent("Features/githubStars", isDirectory: true)

        let first = FeatureStorage.migrateLegacyDirectoryIfNeeded(from: legacy, to: destination)
        #expect(first.standardizedFileURL == destination.standardizedFileURL)
        try write(Data("new-cache".utf8), to: destination.appendingPathComponent("cache.json"))
        try write(Data("legacy-updated".utf8), to: legacy.appendingPathComponent("cache.json"))
        try write(Data("legacy-only".utf8), to: legacy.appendingPathComponent("legacy-only.json"))

        let second = FeatureStorage.migrateLegacyDirectoryIfNeeded(from: legacy, to: destination)
        #expect(second.standardizedFileURL == destination.standardizedFileURL)
        #expect(try Data(contentsOf: destination.appendingPathComponent("cache.json")) == Data("new-cache".utf8))
        // 不重复复制出旧目录里后来新增的内容。
        #expect(!FileManager.default.fileExists(atPath: destination.appendingPathComponent("legacy-only.json").path))
    }

    @Test("目标已存在时直接使用目标，旧目录不参与")
    func existingDestinationWins() throws {
        let root = try tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let legacy = root.appendingPathComponent("Hosts", isDirectory: true)
        try write(Data("legacy".utf8), to: legacy.appendingPathComponent("state.json"))
        let destination = root.appendingPathComponent("Features/hosts", isDirectory: true)
        try write(Data("current".utf8), to: destination.appendingPathComponent("state.json"))

        let resolved = FeatureStorage.migrateLegacyDirectoryIfNeeded(from: legacy, to: destination)
        #expect(resolved.standardizedFileURL == destination.standardizedFileURL)
        #expect(try Data(contentsOf: destination.appendingPathComponent("state.json")) == Data("current".utf8))
        #expect(try Data(contentsOf: legacy.appendingPathComponent("state.json")) == Data("legacy".utf8))
    }

    @Test("迁移失败回退旧目录，不留下半截目标目录")
    func failureFallsBackToLegacy() throws {
        let root = try tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let legacy = root.appendingPathComponent("NetworkMonitor", isDirectory: true)
        try write(Data("db".utf8), to: legacy.appendingPathComponent("traffic.sqlite"))
        // 用普通文件占住 Features 父路径，迫使创建暂存目录失败。
        try Data("not-a-directory".utf8).write(to: root.appendingPathComponent("Features"))
        let destination = root.appendingPathComponent("Features/networkMonitor", isDirectory: true)

        let resolved = FeatureStorage.migrateLegacyDirectoryIfNeeded(from: legacy, to: destination)
        #expect(resolved.standardizedFileURL == legacy.standardizedFileURL)
        #expect(try Data(contentsOf: legacy.appendingPathComponent("traffic.sqlite")) == Data("db".utf8))
    }

    @Test("旧目录不存在时直接返回新目录，不创建任何迁移残留")
    func noLegacyReturnsDestination() throws {
        let root = try tempRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let legacy = root.appendingPathComponent("Hosts", isDirectory: true)
        let destination = root.appendingPathComponent("Features/hosts", isDirectory: true)

        let resolved = FeatureStorage.migrateLegacyDirectoryIfNeeded(from: legacy, to: destination)
        #expect(resolved.standardizedFileURL == destination.standardizedFileURL)
        #expect(!FileManager.default.fileExists(atPath: destination.path))
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Features").path))
    }
}
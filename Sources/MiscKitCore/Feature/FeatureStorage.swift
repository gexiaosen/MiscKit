import Foundation

/// 功能的存储归属地：一个功能一个目录，目录里放它自己的数据库、文件与 settings.json。
///
/// - 所有功能统一落在 `Application Support/<bundle 目录>/Features/<feature-id>/`；
/// - 历史上已经在用的旧目录（`NetworkMonitor/`、`OTP/`、`GitHubStars/`、`Hosts/`）通过
///   `legacyDirectoryName` 指定来源，首次访问时整目录复制并校验后原子迁入 `Features/<id>/`；
///   旧目录保留作为回退，迁移失败时继续读旧目录，不丢数据、不影响启动。
public struct FeatureStorage: Sendable {
    public let id: ToolID
    public let directory: URL

    public init(id: ToolID, directory: URL) {
        self.id = id
        self.directory = directory
    }

    /// 标准归属地：统一为 `Features/<id>/`；传 `legacyDirectoryName` 时先做一次性整目录迁移。
    public static func standard(for id: ToolID, legacyDirectoryName: String? = nil) -> FeatureStorage {
        let destination = AppStoragePaths.subdirectory("Features")
            .appendingPathComponent(id.rawValue, isDirectory: true)
        guard let legacyDirectoryName else {
            return FeatureStorage(id: id, directory: destination)
        }
        let legacy = AppStoragePaths.subdirectory(legacyDirectoryName)
        let resolved = migrateLegacyDirectoryIfNeeded(from: legacy, to: destination)
        return FeatureStorage(id: id, directory: resolved)
    }

    /// 一次性整目录迁移：旧目录 → 同卷隐藏暂存目录 → 逐项校验文件/大小 → 原子改名到目标。
    /// 目标已存在时直接使用目标（幂等，不覆盖新数据）；旧目录始终保留，迁移失败则回退旧目录。
    @discardableResult
    static func migrateLegacyDirectoryIfNeeded(from legacy: URL, to destination: URL) -> URL {
        let fm = FileManager.default
        if fm.fileExists(atPath: destination.path) { return destination }

        migrationLock.lock()
        defer { migrationLock.unlock() }
        if fm.fileExists(atPath: destination.path) { return destination }

        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: legacy.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return destination
        }

        let parent = destination.deletingLastPathComponent()
        let staging = parent.appendingPathComponent(
            ".\(destination.lastPathComponent).migrating-\(UUID().uuidString)", isDirectory: true)
        do {
            try fm.createDirectory(at: parent, withIntermediateDirectories: true)
            try fm.copyItem(at: legacy, to: staging)
            try verifyDirectoryCopy(from: legacy, to: staging)
            try fm.moveItem(at: staging, to: destination)
            return destination
        } catch {
            try? fm.removeItem(at: staging)
            NSLog("MiscKit 功能目录迁移失败，继续使用旧目录 %@：%@",
                  legacy.path, error.localizedDescription)
            return legacy
        }
    }

    /// 校验整目录复制完整性：相对路径集合与每个常规文件字节数必须完全一致。
    private static func verifyDirectoryCopy(from source: URL, to copy: URL) throws {
        struct VerifyError: LocalizedError {
            var errorDescription: String? { "目录复制校验不一致" }
        }
        func snapshot(_ root: URL) throws -> [String: Int64] {
            let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .fileSizeKey]
            guard let enumerator = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: keys) else { return [:] }
            var result: [String: Int64] = [:]
            let prefix = root.standardizedFileURL.path + "/"
            for case let url as URL in enumerator {
                let values = try url.resourceValues(forKeys: Set(keys))
                let path = url.standardizedFileURL.path
                guard path.hasPrefix(prefix) else { continue }
                let relative = String(path.dropFirst(prefix.count))
                if values.isDirectory == true {
                    result[relative] = -1
                } else if values.isRegularFile == true {
                    result[relative] = Int64(values.fileSize ?? -2)
                }
            }
            return result
        }
        guard try snapshot(source) == snapshot(copy) else { throw VerifyError() }
    }

    private static let migrationLock = NSLock()

    public func file(_ name: String) -> URL {
        directory.appendingPathComponent(name, isDirectory: false)
    }

    /// 本功能的设置文件：`settings.json`。传入旧键时做一次性迁移（见 `FeatureSettings.migrateLegacy`）。
    @MainActor
    public func settings(legacyDefaults: UserDefaults? = nil,
                         legacyKeys: [String] = []) -> FeatureSettings {
        let settings = FeatureSettings(fileURL: file("settings.json"))
        if let legacyDefaults {
            settings.migrateLegacy(defaults: legacyDefaults, keys: legacyKeys)
        }
        return settings
    }
}
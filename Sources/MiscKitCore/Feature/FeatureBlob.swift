import Foundation

/// 功能自己的数据文件：功能目录下的一个文件，原子写、按需建目录。
/// 给「数据是一整块 Codable / 原始字节」的功能用（如稿纸的 sheets.json、色彩收藏的 favorites.json）；
/// 标量开关用 `FeatureSettings`。
public struct FeatureBlob: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public var exists: Bool {
        FileManager.default.fileExists(atPath: fileURL.path)
    }

    public func load() -> Data? {
        try? Data(contentsOf: fileURL)
    }

    @discardableResult
    public func save(_ data: Data) -> Bool {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: fileURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// 一次性迁移：文件不存在、旧 `UserDefaults` 里有该键时，把旧值交给 `transform` 转成 Data 写入文件；
    /// **写盘成功后才删旧键**，重复调用幂等。`transform` 返回 nil 表示旧值转不了，旧键保留不动。
    @discardableResult
    public func migrateLegacy(defaults: UserDefaults, key: String, transform: (Any) -> Data?) -> Bool {
        guard !exists, let legacy = defaults.object(forKey: key), let data = transform(legacy) else {
            return false
        }
        guard save(data) else { return false }
        defaults.removeObject(forKey: key)
        return true
    }

    /// 旧 `UserDefaults` 里直接存的就是 Data（如旧稿纸的 `calc.sheets.v1`）。
    @discardableResult
    public func migrateLegacyData(defaults: UserDefaults, key: String) -> Bool {
        migrateLegacy(defaults: defaults, key: key) { $0 as? Data }
    }

    /// 旧位置文件一次性复制到功能目录：目标不存在、旧文件存在时把旧字节原样写入目标（原子写），
    /// **旧文件保留不动**（回退安全；下次启动目标已存在就不再做任何事）。
    @discardableResult
    public func migrateLegacyFile(legacyURL: URL) -> Bool {
        guard !exists, legacyURL.standardizedFileURL != fileURL.standardizedFileURL,
              let data = try? Data(contentsOf: legacyURL) else { return false }
        return save(data)
    }
}
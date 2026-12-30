import CoreFoundation
import Foundation

/// 功能自己的持久设置：一个功能一个 `settings.json`，放在它自己的目录里。
///
/// 与全局 `UserDefaults` 标准域的区别是「归属」：键、值、删除都跟着功能目录走，
/// 备份/导出/清理功能数据时一起处理；主框架的 `AppSettings` 不再装任何功能私有字段。
/// 只支持标量（bool / string / int / double），够放开关与阈值；复杂数据归功能自己的库/文件。
@MainActor
public final class FeatureSettings {
    public enum Value: Codable, Equatable, Sendable {
        case bool(Bool)
        case string(String)
        case int(Int)
        case double(Double)

        public init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            if let value = try? container.decode(Bool.self) {
                self = .bool(value)
            } else if let value = try? container.decode(Int.self) {
                self = .int(value)
            } else if let value = try? container.decode(Double.self) {
                self = .double(value)
            } else if let value = try? container.decode(String.self) {
                self = .string(value)
            } else {
                throw DecodingError.dataCorruptedError(
                    in: container, debugDescription: "unsupported FeatureSettings value")
            }
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .bool(let value): try container.encode(value)
            case .string(let value): try container.encode(value)
            case .int(let value): try container.encode(value)
            case .double(let value): try container.encode(value)
            }
        }
    }

    private let fileURL: URL
    private let existedAtLoad: Bool
    private var values: [String: Value]
    /// 最近一次写入是否成功。写盘失败不抛错打断交互（与 UserDefaults 的容错一致），
    /// 诊断时可看这一个字段。
    public private(set) var lastSaveFailed = false

    public init(fileURL: URL) {
        self.fileURL = fileURL
        let fm = FileManager.default
        existedAtLoad = fm.fileExists(atPath: fileURL.path)
        if existedAtLoad, let data = try? Data(contentsOf: fileURL) {
            if let decoded = try? JSONDecoder().decode([String: Value].self, from: data) {
                values = decoded
            } else {
                // 功能目录的 settings.json 也可能是该功能自己的复杂 JSON 快照（如提醒计划），
                // 合法的 JSON 对象不能误判为损坏文件；只有真正解不开的文件才留 .broken 备份。
                let isOtherJSONObject = (try? JSONSerialization.jsonObject(with: data)) is [String: Any]
                if !isOtherJSONObject {
                    let backup = fileURL.appendingPathExtension("broken")
                    if !fm.fileExists(atPath: backup.path) {
                        try? fm.copyItem(at: fileURL, to: backup)
                    }
                }
                values = [:]
            }
        } else {
            values = [:]
        }
    }

    /// 一次性迁移：设置文件原来不存在时，把旧 `UserDefaults` 里的键搬进 settings.json，
    /// 写盘成功后删掉旧键。文件已存在或没有旧键时什么都不做——重复调用是幂等的。
    public func migrateLegacy(defaults: UserDefaults, keys: [String]) {
        guard !existedAtLoad, !keys.isEmpty else { return }
        var migrated: [String: Value] = [:]
        for key in keys {
            guard let object = defaults.object(forKey: key) else { continue }
            if let value = Self.legacyValue(from: object) {
                migrated[key] = value
            }
        }
        guard !migrated.isEmpty else { return }
        for (key, value) in migrated {
            values[key] = value
        }
        // 先写盘再删旧键：写失败就保留旧键，下次启动还能再迁一次。
        if save() {
            for key in migrated.keys {
                defaults.removeObject(forKey: key)
            }
        }
    }

    // MARK: 读

    public func bool(_ key: String, default defaultValue: Bool) -> Bool {
        if case .bool(let value) = values[key] { return value }
        return defaultValue
    }

    public func string(_ key: String, default defaultValue: String) -> String {
        if case .string(let value) = values[key] { return value }
        return defaultValue
    }

    public func int(_ key: String, default defaultValue: Int) -> Int {
        switch values[key] {
        case .int(let value): return value
        case .double(let value): return Int(value)
        default: return defaultValue
        }
    }

    public func double(_ key: String, default defaultValue: Double) -> Double {
        switch values[key] {
        case .double(let value): return value
        case .int(let value): return Double(value)
        default: return defaultValue
        }
    }

    // MARK: 写

    public func set(_ key: String, bool value: Bool) {
        if values[key] == .bool(value) { return }
        values[key] = .bool(value)
        save()
    }

    public func set(_ key: String, string value: String) {
        if values[key] == .string(value) { return }
        values[key] = .string(value)
        save()
    }

    public func set(_ key: String, int value: Int) {
        if values[key] == .int(value) { return }
        values[key] = .int(value)
        save()
    }

    public func set(_ key: String, double value: Double) {
        if values[key] == .double(value) { return }
        values[key] = .double(value)
        save()
    }

    public func remove(_ key: String) {
        guard values.removeValue(forKey: key) != nil else { return }
        save()
    }

    @discardableResult
    private func save() -> Bool {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(values)
            try data.write(to: fileURL, options: .atomic)
            lastSaveFailed = false
            return true
        } catch {
            lastSaveFailed = true
            return false
        }
    }

    /// 旧 UserDefaults 对象转成我们的标量：必须按 CoreFoundation 类型区分 Bool 与数字
    /// （NSNumber 桥接后 `as? Bool` 会把 1 也当 true）。
    private static func legacyValue(from object: Any) -> Value? {
        if let number = object as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return .bool(number.boolValue)
            }
            let double = number.doubleValue
            if double == double.rounded(), double >= Double(Int.min), double <= Double(Int.max) {
                return .int(number.intValue)
            }
            return .double(double)
        }
        if let string = object as? String { return .string(string) }
        return nil
    }
}
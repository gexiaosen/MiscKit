import Foundation
import Observation

/// 收藏的颜色。只存色值本身（十六进制），不存来源与名字 ——
/// 名字是别人的色板说法，收藏的是"我要反复用的这一格"。
///
/// 存储：功能自己的目录（`Features/color/favorites.json`，`FeatureBlob`）；
/// 旧版存在标准 `UserDefaults` 的 `color.favorites.v1` 在首次加载时一次性迁入并删除旧键。
@MainActor
@Observable
public final class ColorStore {
    public static let shared = ColorStore(storage: .standard(for: .color), legacyDefaults: .standard)

    private static let legacyKey = "color.favorites.v1"

    private let blob: FeatureBlob
    /// 上限只是防呆：收藏夹是给人翻的，不是数据库
    public let retention = 120

    public private(set) var favorites: [ColorValue] = []

    public init(storage: FeatureStorage, legacyDefaults: UserDefaults? = nil) {
        let blob = FeatureBlob(fileURL: storage.file("favorites.json"))
        if let legacyDefaults {
            blob.migrateLegacy(defaults: legacyDefaults, key: Self.legacyKey) { legacy in
                guard let array = legacy as? [Any] else { return nil }
                let hexes = array.compactMap { $0 as? String }
                return try? JSONEncoder().encode(hexes)
            }
        }
        self.blob = blob
        reload()
    }

    public func contains(_ value: ColorValue) -> Bool {
        favorites.contains { $0.hexString == value.hexString }
    }

    @discardableResult
    public func toggle(_ value: ColorValue) -> Bool {
        if contains(value) {
            remove(value)
            return false
        }
        add(value)
        return true
    }

    public func add(_ value: ColorValue) {
        guard !contains(value) else { return }
        favorites.insert(value, at: 0)
        if favorites.count > retention { favorites.removeLast(favorites.count - retention) }
        persist()
    }

    public func remove(_ value: ColorValue) {
        favorites.removeAll { $0.hexString == value.hexString }
        persist()
    }

    public func clear() {
        favorites.removeAll()
        persist()
    }

    private func reload() {
        guard let data = blob.load(),
              let stored = try? JSONDecoder().decode([String].self, from: data) else { return }
        favorites = stored.compactMap { ColorValue(hex: $0) }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(favorites.map(\.hexString)) else { return }
        blob.save(data)
    }
}
import Foundation
import Observation

/// 收藏的颜色。只存色值本身（十六进制），不存来源与名字 ——
/// 名字是别人的色板说法，收藏的是"我要反复用的这一格"。
@MainActor
@Observable
public final class ColorStore {
    public static let shared = ColorStore()

    private let defaults: UserDefaults
    private let key = "color.favorites.v1"
    /// 上限只是防呆：收藏夹是给人翻的，不是数据库
    public let retention = 120

    public private(set) var favorites: [ColorValue] = []

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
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
        guard let stored = defaults.array(forKey: key) as? [String] else { return }
        favorites = stored.compactMap { ColorValue(hex: $0) }
    }

    private func persist() {
        defaults.set(favorites.map(\.hexString), forKey: key)
    }
}
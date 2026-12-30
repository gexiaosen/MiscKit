import Foundation
import Observation

public enum FileViewMode: String, CaseIterable, Sendable {
    case list, split
}

/// 文件搜索的持久化偏好：范围与排序必须记忆。落在 `Features/files/search-settings.json`。
@MainActor
@Observable
public final class FileSearchSettings {
    public static let shared = FileSearchSettings(
        fileURL: FileSearchSettings.defaultFileURL, legacyDefaults: .standard)

    public static var defaultFileURL: URL {
        FeatureStorage.standard(for: .files).file("search-settings.json")
    }

    public var scope: FileScope {
        didSet { persist() }
    }
    public var sort: FileSort {
        didSet { persist() }
    }
    /// 排序方向。字段本身有默认方向，用户翻过一次就记住，重开面板保持一致。
    public var sortAscending: Bool {
        didSet { persist() }
    }
    public var directories: [URL] {
        didSet { persist() }
    }
    public var viewMode: FileViewMode {
        didSet { persist() }
    }

    @ObservationIgnored private let blob: FeatureBlob

    public init(fileURL: URL = FileSearchSettings.defaultFileURL,
                legacyDefaults: UserDefaults? = nil) {
        let blob = FeatureBlob(fileURL: fileURL)
        self.blob = blob
        if let legacyDefaults {
            Self.migrateLegacyIfNeeded(blob: blob, defaults: legacyDefaults)
        }
        if let data = blob.load(), let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) {
            let storedSort = FileSort(rawValue: snapshot.sort) ?? .relevance
            scope = FileScope(rawValue: snapshot.scope) ?? .mac
            sort = storedSort
            sortAscending = snapshot.sortAscending
            directories = snapshot.directories.map { URL(fileURLWithPath: $0) }
            viewMode = FileViewMode(rawValue: snapshot.viewMode) ?? .split
        } else {
            scope = .mac
            sort = .relevance
            sortAscending = FileSort.relevance.defaultAscending
            directories = []
            viewMode = .split
        }
    }

    public func addDirectory(_ url: URL) {
        guard !directories.contains(where: { $0.path == url.path }) else { return }
        directories.append(url)
    }

    public func removeDirectory(_ url: URL) {
        directories.removeAll { $0.path == url.path }
        if directories.isEmpty { scope = .mac }
    }

    private struct Snapshot: Codable {
        let scope: String
        let sort: String
        let sortAscending: Bool
        let directories: [String]
        let viewMode: String
    }

    private func persist() {
        let snapshot = Snapshot(scope: scope.rawValue, sort: sort.rawValue, sortAscending: sortAscending,
                                directories: directories.map(\.path), viewMode: viewMode.rawValue)
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        _ = blob.save(data)
    }

    private static func migrateLegacyIfNeeded(blob: FeatureBlob, defaults: UserDefaults) {
        guard !blob.exists else { return }
        let keys = Key.allKeys
        guard keys.contains(where: { defaults.object(forKey: $0) != nil }) else { return }
        let storedSort = FileSort(rawValue: defaults.string(forKey: Key.sort) ?? "") ?? .relevance
        let snapshot = Snapshot(
            scope: (FileScope(rawValue: defaults.string(forKey: Key.scope) ?? "") ?? .mac).rawValue,
            sort: storedSort.rawValue,
            sortAscending: defaults.object(forKey: Key.sortAscending) as? Bool ?? storedSort.defaultAscending,
            directories: defaults.stringArray(forKey: Key.directories) ?? [],
            viewMode: (FileViewMode(rawValue: defaults.string(forKey: Key.viewMode) ?? "") ?? .split).rawValue)
        guard let data = try? JSONEncoder().encode(snapshot), blob.save(data) else { return }
        for key in keys { defaults.removeObject(forKey: key) }
    }

    private enum Key {
        static let scope = "file.scope.v1"
        static let sort = "file.sort.v1"
        static let sortAscending = "file.sortAscending.v1"
        static let directories = "file.directories.v1"
        static let viewMode = "file.viewMode.v1"
        static let allKeys = [scope, sort, sortAscending, directories, viewMode]
    }
}

/// 固定与最近打开：固定优先，最近按时间倒序且去重。落在 `Features/files/history.json`。
@MainActor
@Observable
public final class FileHistoryStore {
    public static let shared = FileHistoryStore(
        fileURL: FileHistoryStore.defaultFileURL, legacyDefaults: .standard)
    public private(set) var pins: [URL]
    public private(set) var recents: [URL]

    public static var defaultFileURL: URL {
        FeatureStorage.standard(for: .files).file("history.json")
    }

    @ObservationIgnored private let blob: FeatureBlob
    private let maxRecents = 9

    public init(fileURL: URL = FileHistoryStore.defaultFileURL,
                legacyDefaults: UserDefaults? = nil) {
        let blob = FeatureBlob(fileURL: fileURL)
        self.blob = blob
        if let legacyDefaults {
            Self.migrateLegacyIfNeeded(blob: blob, defaults: legacyDefaults)
        }
        if let data = blob.load(), let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) {
            pins = snapshot.pins.map { URL(fileURLWithPath: $0) }
            recents = snapshot.recents.map { URL(fileURLWithPath: $0) }
        } else {
            pins = []
            recents = []
        }
        pruneMissing()
    }

    public func recordOpen(_ url: URL) {
        let clean = URL(fileURLWithPath: url.standardizedFileURL.path)
        recents.removeAll { $0.path == clean.path }
        recents.insert(clean, at: 0)
        if recents.count > maxRecents { recents.removeLast(recents.count - maxRecents) }
        save()
    }

    public func togglePin(_ url: URL) {
        let clean = URL(fileURLWithPath: url.standardizedFileURL.path)
        if let index = pins.firstIndex(where: { $0.path == clean.path }) {
            pins.remove(at: index)
        } else {
            pins.insert(clean, at: 0)
        }
        save()
    }

    public func isPinned(_ url: URL) -> Bool {
        pins.contains { $0.path == url.standardizedFileURL.path }
    }

    /// 空查询时的候选：固定 + 最近，路径去重。
    public func candidates() -> [(url: URL, origin: FileOrigin)] {
        var seen = Set<String>()
        var out: [(URL, FileOrigin)] = []
        for url in pins where seen.insert(url.path).inserted { out.append((url, .pinned)) }
        for url in recents where seen.insert(url.path).inserted { out.append((url, .recent)) }
        return out
    }

    private struct Snapshot: Codable {
        let pins: [String]
        let recents: [String]
    }

    private func pruneMissing() {
        let fm = FileManager.default
        pins.removeAll { !fm.fileExists(atPath: $0.path) }
        recents.removeAll { !fm.fileExists(atPath: $0.path) }
        save()
    }

    private func save() {
        let snapshot = Snapshot(pins: pins.map(\.path), recents: recents.map(\.path))
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        _ = blob.save(data)
    }

    private static func migrateLegacyIfNeeded(blob: FeatureBlob, defaults: UserDefaults) {
        guard !blob.exists else { return }
        guard defaults.object(forKey: Key.pins) != nil || defaults.object(forKey: Key.recents) != nil else { return }
        let snapshot = Snapshot(pins: defaults.stringArray(forKey: Key.pins) ?? [],
                                recents: defaults.stringArray(forKey: Key.recents) ?? [])
        guard let data = try? JSONEncoder().encode(snapshot), blob.save(data) else { return }
        defaults.removeObject(forKey: Key.pins)
        defaults.removeObject(forKey: Key.recents)
    }

    private enum Key {
        static let pins = "file.pins.v1"
        static let recents = "file.recents.v1"
    }
}

/// 目录别名：`报价` → 指定目录。别名精确命中时优先于 Spotlight。落在 `Features/files/aliases.json`。
@MainActor
@Observable
public final class FileAliasStore {
    public static let shared = FileAliasStore(
        fileURL: FileAliasStore.defaultFileURL, legacyDefaults: .standard)
    public private(set) var aliases: [String: URL]

    public static var defaultFileURL: URL {
        FeatureStorage.standard(for: .files).file("aliases.json")
    }

    @ObservationIgnored private let blob: FeatureBlob

    public init(fileURL: URL = FileAliasStore.defaultFileURL,
                legacyDefaults: UserDefaults? = nil) {
        let blob = FeatureBlob(fileURL: fileURL)
        self.blob = blob
        if let legacyDefaults {
            Self.migrateLegacyIfNeeded(blob: blob, defaults: legacyDefaults)
        }
        var loaded: [String: URL] = [:]
        if let data = blob.load(), let stored = try? JSONDecoder().decode([String: String].self, from: data) {
            for (name, path) in stored {
                loaded[name] = URL(fileURLWithPath: path)
            }
        }
        aliases = loaded
    }

    public func set(_ name: String, for url: URL) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        aliases[clean] = URL(fileURLWithPath: url.standardizedFileURL.path)
        save()
    }

    public func remove(_ name: String) {
        aliases[name] = nil
        save()
    }

    public func alias(for url: URL) -> String? {
        aliases.first { $0.value.path == url.standardizedFileURL.path }?.key
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(aliases.mapValues(\.path)) else { return }
        _ = blob.save(data)
    }

    private static func migrateLegacyIfNeeded(blob: FeatureBlob, defaults: UserDefaults) {
        guard !blob.exists, let stored = defaults.dictionary(forKey: Key.aliases) as? [String: String] else { return }
        guard let data = try? JSONEncoder().encode(stored), blob.save(data) else { return }
        defaults.removeObject(forKey: Key.aliases)
    }

    private enum Key {
        static let aliases = "file.aliases.v1"
    }
}

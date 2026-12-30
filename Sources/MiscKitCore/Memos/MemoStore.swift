import Foundation
import Observation

/// 备忘存储：功能自己的目录 `Features/memo/memos.json`。
/// 与 QuicklinkStore 同一套路：原子写、坏 JSON 先备份 `.broken` 再当空跑。
/// 旧版放在支持目录根部的 `memos.json` 首次加载时一次性复制到这里（旧文件保留一个版本，回退安全）。
@MainActor
@Observable
public final class MemoStore {
    public static let shared = MemoStore(
        fileURL: MemoStore.defaultFileURL, legacyFileURL: MemoStore.legacyFileURL)

    public static var defaultFileURL: URL {
        FeatureStorage.standard(for: .memo).file("memos.json")
    }

    /// 旧版文件位置（只读：迁移来源与迁移失败时的只读兜底）。
    public static var legacyFileURL: URL {
        AppStoragePaths.file("memos.json")
    }

    /// 新建的在前；编辑不挪动位置，避免在列表里改字时被排序甩走。
    public private(set) var memos: [Memo] = []

    @ObservationIgnored private let fileURL: URL

    public init(fileURL: URL = MemoStore.defaultFileURL, legacyFileURL: URL? = nil) {
        self.fileURL = fileURL
        if let legacyFileURL, legacyFileURL != fileURL {
            FeatureBlob(fileURL: fileURL).migrateLegacyFile(legacyURL: legacyFileURL)
        }
        if FileManager.default.fileExists(atPath: fileURL.path) {
            memos = Self.load(from: fileURL)
        } else if let legacyFileURL {
            memos = Self.load(from: legacyFileURL)
        } else {
            memos = []
        }
    }

    public func memo(id: UUID) -> Memo? {
        memos.first { $0.id == id }
    }

    /// 空内容不建；只有真实写盘成功才提交内存状态。
    @discardableResult
    public func add(text: String, now: Date = Date()) throws -> Memo? {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        let memo = Memo(text: text, createdAt: now, updatedAt: now)
        var updated = memos
        updated.insert(memo, at: 0)
        try persist(updated)
        memos = updated
        return memo
    }

    /// 内容为空或不存在返回 false（不删原内容，防手滑清空）；内容没变不写盘。
    @discardableResult
    public func update(id: UUID, text: String, now: Date = Date()) throws -> Bool {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        guard let index = memos.firstIndex(where: { $0.id == id }) else { return false }
        guard memos[index].text != text else { return true }
        var updated = memos
        updated[index].text = text
        updated[index].updatedAt = now
        try persist(updated)
        memos = updated
        return true
    }

    /// 置顶/取消置顶只写元数据，不改内容与更新时间；不存在返回 false。
    @discardableResult
    public func setPinned(id: UUID, pinned: Bool) throws -> Bool {
        guard let index = memos.firstIndex(where: { $0.id == id }) else { return false }
        guard memos[index].pinned != pinned else { return true }
        var updated = memos
        updated[index].pinned = pinned
        try persist(updated)
        memos = updated
        return true
    }

    public func remove(id: UUID) throws {
        let updated = memos.filter { $0.id != id }
        guard updated.count != memos.count else { return }
        try persist(updated)
        memos = updated
    }

    /// 标题/正文包含匹配；标题命中排在正文命中前，同分新更新的在前。
    public func search(_ term: String) -> [Memo] {
        let q = term.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return memos }
        var scored: [(rank: Int, updated: Date, index: Int, memo: Memo)] = []
        for (index, memo) in memos.enumerated() {
            let title = memo.title.lowercased()
            let body = memo.text.lowercased()
            var best = 0
            if title == q { best = 100 }
            else if title.hasPrefix(q) { best = 80 }
            else if title.contains(q) { best = 60 }
            else if body.contains(q) { best = 40 }
            if best > 0 { scored.append((best, memo.updatedAt, index, memo)) }
        }
        scored.sort { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank > rhs.rank }
            if lhs.updated != rhs.updated { return lhs.updated > rhs.updated }
            return lhs.index < rhs.index
        }
        return scored.map(\.memo)
    }

    /// 合并备份：相同 ID 保留本机；任何校验或写盘失败都不提交这次候选数组。
    public func merge(_ incoming: [Memo]) throws -> UserContentMergeResult {
        var updated = memos
        var ids = Set(memos.map(\.id))
        var added = 0
        var skipped = 0
        for memo in incoming {
            guard !memo.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw UserContentBackupError.invalidContent("memos.text")
            }
            guard ids.insert(memo.id).inserted else {
                skipped += 1
                continue
            }
            updated.append(memo)
            added += 1
        }
        if added > 0 { try persist(updated) }
        memos = updated
        return UserContentMergeResult(added: added, skipped: skipped)
    }

    private func persist(_ updated: [Memo]) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(updated)
        try data.write(to: fileURL, options: .atomic)
    }

    private static func load(from url: URL) -> [Memo] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        if let memos = try? JSONDecoder().decode([Memo].self, from: data) { return memos }
        let backup = url.deletingPathExtension().appendingPathExtension("broken.json")
        try? FileManager.default.removeItem(at: backup)
        try? FileManager.default.copyItem(at: url, to: backup)
        NSLog("MiscKit 备忘 JSON 解不开，已备份到 %@", backup.path)
        return []
    }
}
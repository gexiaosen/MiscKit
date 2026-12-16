import Foundation
import Observation

/// 备忘存储：`Application Support/MiscKit/memos.json`。
/// 与 QuicklinkStore 同一套路：原子写、坏 JSON 先备份 `.broken` 再当空跑。
@MainActor
@Observable
public final class MemoStore {
    public static let shared = MemoStore()

    public static var defaultFileURL: URL {
        AppStoragePaths.file("memos.json")
    }

    /// 新建的在前；编辑不挪动位置，避免在列表里改字时被排序甩走。
    public private(set) var memos: [Memo] = []

    @ObservationIgnored private let fileURL: URL

    public init(fileURL: URL = MemoStore.defaultFileURL) {
        self.fileURL = fileURL
        memos = Self.load(from: fileURL)
    }

    public func memo(id: UUID) -> Memo? {
        memos.first { $0.id == id }
    }

    /// 空内容不建；返回新建的备忘。
    @discardableResult
    public func add(text: String, now: Date = Date()) -> Memo? {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        let memo = Memo(text: text, createdAt: now, updatedAt: now)
        memos.insert(memo, at: 0)
        persist()
        return memo
    }

    /// 内容为空或不存在返回 false（不删原内容，防手滑清空）；内容没变不写盘。
    @discardableResult
    public func update(id: UUID, text: String, now: Date = Date()) -> Bool {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        guard let index = memos.firstIndex(where: { $0.id == id }) else { return false }
        guard memos[index].text != text else { return true }
        memos[index].text = text
        memos[index].updatedAt = now
        persist()
        return true
    }

    public func remove(id: UUID) {
        memos.removeAll { $0.id == id }
        persist()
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

    private func persist() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(memos)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            NSLog("MiscKit 备忘保存失败: %@", error.localizedDescription)
        }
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
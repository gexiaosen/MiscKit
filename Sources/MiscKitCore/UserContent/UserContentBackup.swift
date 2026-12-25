import Foundation

/// 普通用户内容的明文备份。OTP 密钥、Hosts、系统设置和索引永远不属于这个文件。
public struct UserContentBackup: Codable, Equatable, Sendable {
    public static let formatIdentifier = "misckit.user-content.backup"
    public static let currentVersion = 1

    public var format: String
    public var version: Int
    public var createdAt: Date
    public var appVersion: String?
    public var memos: [Memo]
    public var snippets: [Snippet]
    public var quicklinks: [Quicklink]
    public var calcSheets: [CalcSheet]

    public init(createdAt: Date = Date(), appVersion: String? = nil,
                memos: [Memo], snippets: [Snippet], quicklinks: [Quicklink], calcSheets: [CalcSheet]) {
        self.format = Self.formatIdentifier
        self.version = Self.currentVersion
        self.createdAt = createdAt
        self.appVersion = appVersion
        self.memos = memos
        self.snippets = snippets
        self.quicklinks = quicklinks
        self.calcSheets = calcSheets
    }

    public var isEmpty: Bool {
        memos.isEmpty && snippets.isEmpty && quicklinks.isEmpty && calcSheets.isEmpty
    }
}

public struct UserContentMergeResult: Equatable, Sendable {
    public let added: Int
    public let skipped: Int

    public init(added: Int, skipped: Int) {
        self.added = added
        self.skipped = skipped
    }
}

public struct UserContentRestorePreview: Equatable, Sendable {
    public let createdAt: Date
    public let memos: Int
    public let snippets: Int
    public let quicklinks: Int
    public let calcSheets: Int

    public var total: Int { memos + snippets + quicklinks + calcSheets }
}

public struct UserContentRestoreReport: Equatable, Sendable {
    public let memos: UserContentMergeResult
    public let snippets: UserContentMergeResult
    public let quicklinks: UserContentMergeResult
    public let calcSheets: UserContentMergeResult

    public var totalAdded: Int {
        memos.added + snippets.added + quicklinks.added + calcSheets.added
    }
}

public enum UserContentBackupError: Error, LocalizedError, Equatable {
    case invalidFormat
    case unsupportedVersion(Int)
    case fileTooLarge
    case emptyBackup
    case invalidContent(String)

    public var errorDescription: String? {
        switch self {
        case .invalidFormat: return L10n.Settings.UserContent.invalidFile
        case .unsupportedVersion(let version):
            return L10n.Settings.UserContent.unsupportedVersion(version)
        case .fileTooLarge: return L10n.Settings.UserContent.fileTooLarge
        case .emptyBackup: return L10n.Settings.UserContent.emptyBackup
        case .invalidContent(let field): return L10n.Settings.UserContent.invalidContent(field)
        }
    }
}

/// 导出、校验、预览和合并恢复都走这里。视图不自行拼 JSON，也不直接改四个 Store。
@MainActor
public struct UserContentBackupManager {
    public static let maxFileBytes = 64 * 1024 * 1024

    private let memoStore: MemoStore
    private let snippetStore: SnippetStore
    private let quicklinkStore: QuicklinkStore
    private let calcStore: CalcStore

    public init(memoStore: MemoStore = .shared, snippetStore: SnippetStore = .shared,
                quicklinkStore: QuicklinkStore = .shared, calcStore: CalcStore = .shared) {
        self.memoStore = memoStore
        self.snippetStore = snippetStore
        self.quicklinkStore = quicklinkStore
        self.calcStore = calcStore
    }

    public func exportData(appVersion: String? = nil, now: Date = Date()) throws -> Data {
        let backup = UserContentBackup(createdAt: now, appVersion: appVersion,
                                       memos: memoStore.memos, snippets: snippetStore.snippets,
                                       quicklinks: quicklinkStore.links, calcSheets: calcStore.sheets)
        return try Self.encode(backup)
    }

    public static func encode(_ backup: UserContentBackup) throws -> Data {
        try validate(backup)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(backup)
        guard data.count <= maxFileBytes else { throw UserContentBackupError.fileTooLarge }
        return data
    }

    public func load(from url: URL) throws -> UserContentBackup {
        if let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
           size > Self.maxFileBytes {
            throw UserContentBackupError.fileTooLarge
        }
        return try Self.decode(Data(contentsOf: url))
    }

    public static func decode(_ data: Data) throws -> UserContentBackup {
        guard data.count <= maxFileBytes else { throw UserContentBackupError.fileTooLarge }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let backup: UserContentBackup
        do {
            backup = try decoder.decode(UserContentBackup.self, from: data)
        } catch {
            throw UserContentBackupError.invalidFormat
        }
        try validate(backup)
        return backup
    }

    public func preview(_ backup: UserContentBackup) -> UserContentRestorePreview {
        let memoIDs = Set(memoStore.memos.map(\.id))
        let snippetIDs = Set(snippetStore.snippets.map(\.id))
        let snippetKeywords = Set(snippetStore.snippets.map { $0.keyword.lowercased() })
        let linkIDs = Set(quicklinkStore.links.map(\.id))
        let linkKeywords = Set(quicklinkStore.links.map { $0.keyword.lowercased() })
        let sheetIDs = Set(calcStore.sheets.map(\.id))
        return UserContentRestorePreview(
            createdAt: backup.createdAt,
            memos: backup.memos.count { !memoIDs.contains($0.id) },
            snippets: backup.snippets.count {
                !snippetIDs.contains($0.id) && !snippetKeywords.contains($0.keyword.lowercased())
            },
            quicklinks: backup.quicklinks.count {
                !linkIDs.contains($0.id) && !linkKeywords.contains($0.keyword.lowercased())
            },
            calcSheets: backup.calcSheets.count { !sheetIDs.contains($0.id) }
        )
    }

    /// 合并是幂等的：中途写盘失败可以重试，已导入条目会因 ID／关键词而跳过。
    public func restore(_ backup: UserContentBackup) throws -> UserContentRestoreReport {
        try Self.validate(backup)
        guard !backup.isEmpty else { throw UserContentBackupError.emptyBackup }
        let memos = try memoStore.merge(backup.memos)
        let snippets = try snippetStore.merge(backup.snippets)
        let quicklinks = try quicklinkStore.merge(backup.quicklinks)
        let calcSheets = try calcStore.merge(backup.calcSheets)
        return UserContentRestoreReport(memos: memos, snippets: snippets,
                                        quicklinks: quicklinks, calcSheets: calcSheets)
    }

    public static func exportFileName(now: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "MiscKit-UserContent-\(formatter.string(from: now)).json"
    }

    private static func validate(_ backup: UserContentBackup) throws {
        guard backup.format == UserContentBackup.formatIdentifier else {
            throw UserContentBackupError.invalidFormat
        }
        guard backup.version == UserContentBackup.currentVersion else {
            throw UserContentBackupError.unsupportedVersion(backup.version)
        }
        guard Set(backup.memos.map(\.id)).count == backup.memos.count else {
            throw UserContentBackupError.invalidContent("memos.id")
        }
        for memo in backup.memos where memo.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw UserContentBackupError.invalidContent("memos.text")
        }

        var snippets: [Snippet] = []
        for raw in backup.snippets {
            let snippet = SnippetStore.normalized(raw)
            try SnippetStore.validate(snippet, existing: snippets, editing: nil)
            snippets.append(snippet)
        }
        guard Set(backup.snippets.map(\.id)).count == backup.snippets.count else {
            throw UserContentBackupError.invalidContent("snippets.id")
        }

        var links: [Quicklink] = []
        for raw in backup.quicklinks {
            let link = QuicklinkStore.normalized(raw)
            try QuicklinkStore.validate(link, existing: links, editing: nil)
            links.append(link)
        }
        guard Set(backup.quicklinks.map(\.id)).count == backup.quicklinks.count else {
            throw UserContentBackupError.invalidContent("quicklinks.id")
        }

        guard Set(backup.calcSheets.map(\.id)).count == backup.calcSheets.count else {
            throw UserContentBackupError.invalidContent("calcSheets.id")
        }
        for sheet in backup.calcSheets {
            guard !sheet.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !sheet.rows.isEmpty,
                  Set(sheet.rows.map(\.id)).count == sheet.rows.count else {
                throw UserContentBackupError.invalidContent("calcSheets.rows")
            }
        }
    }
}

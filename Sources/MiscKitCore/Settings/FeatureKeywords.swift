import Foundation
import Observation

/// 「功能入口关键词」的归属与校验规则。
/// 文本片段 / 快捷网址的关键词绑定在每条内容上，不由这里管理；
/// 其余 15 个功能共享「默认词只读保留 + 自定义词追加」模型。
public enum FeatureKeywordCatalog {
    public static let customizableTools: [ToolID] = [
        .apps, .files, .meeting, .otp, .calc, .color, .json, .memo,
        .reminder, .hosts, .system, .settings, .dictionary, .githubStars, .translate, .networkMonitor,
    ]

    /// 关键词跟随内容条目，不在功能详情里维护第二套功能入口词。
    public static let itemBoundTools: [ToolID] = [.snippet, .quicklink]

    public static func supportsCustomization(for id: ToolID) -> Bool {
        customizableTools.contains(id)
    }

    /// 各功能的默认关键词。默认词始终生效，界面只读展示，不允许删除。
    /// 会议返回的是会议号识别锚点词；其余是启动器入口词。
    public static func defaultKeywords(for id: ToolID) -> [String] {
        switch id {
        case .apps:
            return ["app", "apps", "应用", "yingyong"]
        case .files:
            return ["file", "文件", "wenjian"]
        case .meeting:
            return MeetingCodeRecognizer.anchors
        case .otp:
            return ["otp", "验证码", "yanzhengma", "totp"]
        case .calc:
            return ["calc", "js", "算", "稿纸", "gaozhi"]
        case .color:
            return ["colors", "color", "colour", "色典", "色彩", "颜色", "颜色助手", "secai", "sedian", "yanse"]
        case .json:
            return ["json"]
        case .memo:
            return ["memo", "memos", "备忘", "便签", "beiwang"]
        case .reminder:
            return ["remind", "提醒", "tixing", "喝水", "站立", "heshui"]
        case .hosts:
            return ["hosts", "host"]
        case .system:
            return ["系统", "sys", "xitong"]
        case .settings:
            return ["设置", "settings", "shezhi", "sz"]
        case .dictionary:
            return ["dict", "词典", "字典", "cidian", "cd"]
        case .githubStars:
            return ["github", "gh", "ghs", "star", "stars", "github stars", "gh stars",
                    "星标", "星标仓库", "星标管理", "github星标", "github收藏", "xingbiao"]
        case .snippet:
            return ["snippet", "snippets", "snip", "片段", "文本片段", "pianduan"]
        case .quicklink:
            return ["quicklink", "ql", "网址", "wangzhi"]
        case .translate:
            return ["翻译", "translate", "fanyi", "fy"]
        case .networkMonitor:
            return ["net", "netmon", "流量", "traffic", "网络", "liuliang"]
        default:
            return []
        }
    }

    public static func displayName(for id: ToolID) -> String {
        switch id {
        case .apps: return L10n.Tools.Apps.title
        case .files: return L10n.Tools.Files.title
        case .meeting: return L10n.Tools.Meeting.title
        case .otp: return "OTP"
        case .calc: return L10n.Tools.Calc.title
        case .color: return L10n.Tools.Color.title
        case .json: return L10n.Tools.JSON.title
        case .memo: return L10n.Tools.Memo.title
        case .reminder: return L10n.Tools.Reminder.title
        case .hosts: return "Hosts"
        case .system: return L10n.Tools.System.title
        case .settings: return L10n.Tools.Settings.title
        case .dictionary: return L10n.Tools.Dictionary.title
        case .githubStars: return L10n.Tools.GitHubStars.title
        case .translate: return L10n.Tools.Translate.title
        case .networkMonitor: return L10n.Tools.NetworkMonitor.title
        case .snippet: return L10n.Tools.Snippet.title
        case .quicklink: return L10n.Tools.Quicklink.title
        default: return id.rawValue
        }
    }
}

public enum FeatureKeywordError: Error, LocalizedError, Equatable, Sendable {
    case unsupported
    case empty
    case containsWhitespace
    case tooLong
    case duplicateDefault
    case duplicateCustom
    case conflict(owner: String)

    public var errorDescription: String? {
        switch self {
        case .unsupported:
            return L10n.Features.Keywords.errorUnsupported
        case .empty:
            return L10n.Features.Keywords.errorEmpty
        case .containsWhitespace:
            return L10n.Features.Keywords.errorWhitespace
        case .tooLong:
            return L10n.Features.Keywords.errorTooLong
        case .duplicateDefault:
            return L10n.Features.Keywords.errorDuplicateDefault
        case .duplicateCustom:
            return L10n.Features.Keywords.errorDuplicateCustom
        case .conflict(let owner):
            return L10n.Features.Keywords.errorConflict(owner)
        }
    }
}

/// 条目型关键词（文本片段 / 快捷网址）与功能入口词之间的归属查询，校验对称性用。
enum ItemKeywordConflict {
    /// 内建功能的默认词占用方；`excluding` 用于片段先命中自己的保留词错误。
    static func defaultFeatureOwner(for keyword: String, excluding excluded: ToolID? = nil) -> String? {
        let key = keyword.lowercased()
        for id in FeatureKeywordCatalog.customizableTools + FeatureKeywordCatalog.itemBoundTools
        where id != excluded {
            if FeatureKeywordCatalog.defaultKeywords(for: id).contains(where: { $0.lowercased() == key }) {
                return FeatureKeywordCatalog.displayName(for: id)
            }
        }
        return nil
    }

    /// 用户为某个功能追加的自定义词占用方。
    static func customFeatureOwner(for keyword: String, custom: [String: [String]]) -> String? {
        let key = keyword.lowercased()
        for id in FeatureKeywordCatalog.customizableTools {
            if (custom[id.rawValue] ?? []).contains(where: { $0.lowercased() == key }) {
                return FeatureKeywordCatalog.displayName(for: id)
            }
        }
        return nil
    }
}

/// 用户追加的功能入口关键词。默认词表来自 `FeatureKeywordCatalog`，这里只存增量。
@MainActor
@Observable
public final class FeatureKeywordStore {
    public static let shared = FeatureKeywordStore(
        blob: FeatureBlob(fileURL: FeatureStorage.standard(for: .settings).file("feature-keywords.json")),
        legacyDefaults: .standard)

    private static let storageKey = "settings.featureCustomKeywords"
    private static let maxLength = 20

    @ObservationIgnored private let blob: FeatureBlob
    /// 测试注入：返回占用方展示名；nil 表示不检查内容条目关键词。
    @ObservationIgnored private let externalOwner: ((String) -> String?)?
    public private(set) var custom: [String: [String]] = [:]

    /// 自定义入口词归「设置」功能目录 `Features/settings/feature-keywords.json`；
    /// 旧版存在标准设置域 `settings.featureCustomKeywords` 的 Data 首次加载时一次性迁入并删旧键。
    public init(blob: FeatureBlob,
                legacyDefaults: UserDefaults? = nil,
                externalOwner: ((String) -> String?)? = nil) {
        self.blob = blob
        if let legacyDefaults {
            blob.migrateLegacyData(defaults: legacyDefaults, key: Self.storageKey)
        }
        self.externalOwner = externalOwner
        load()
    }

    public func customKeywords(for id: ToolID) -> [String] {
        custom[id.rawValue] ?? []
    }

    public func hasCustomKeywords(for id: ToolID) -> Bool {
        !customKeywords(for: id).isEmpty
    }

    /// 默认词在前、自定义词在后；按小写去重并保留首次出现的写法。
    public func effectiveKeywords(for id: ToolID) -> [String] {
        var seen: Set<String> = []
        var out: [String] = []
        for word in FeatureKeywordCatalog.defaultKeywords(for: id) + customKeywords(for: id) {
            let key = word.lowercased()
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            out.append(word)
        }
        return out
    }

    public func effectiveKeywordSet(for id: ToolID) -> Set<String> {
        Set(effectiveKeywords(for: id).map { $0.lowercased() })
    }

    @discardableResult
    public func add(_ raw: String, to id: ToolID) throws -> String {
        guard FeatureKeywordCatalog.supportsCustomization(for: id) else {
            throw FeatureKeywordError.unsupported
        }
        let word = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !word.isEmpty else { throw FeatureKeywordError.empty }
        guard !word.contains(where: \.isWhitespace) else { throw FeatureKeywordError.containsWhitespace }
        guard word.count <= Self.maxLength else { throw FeatureKeywordError.tooLong }
        let key = word.lowercased()

        let defaults = FeatureKeywordCatalog.defaultKeywords(for: id)
        if defaults.contains(where: { $0.lowercased() == key }) {
            throw FeatureKeywordError.duplicateDefault
        }
        if customKeywords(for: id).contains(where: { $0.lowercased() == key }) {
            throw FeatureKeywordError.duplicateCustom
        }

        // 其他功能（含条目绑定的片段 / 网址）的默认词与自定义词都算占用。
        for other in FeatureKeywordCatalog.customizableTools + FeatureKeywordCatalog.itemBoundTools where other != id {
            let taken = FeatureKeywordCatalog.defaultKeywords(for: other).contains { $0.lowercased() == key }
                || customKeywords(for: other).contains { $0.lowercased() == key }
            if taken {
                throw FeatureKeywordError.conflict(owner: FeatureKeywordCatalog.displayName(for: other))
            }
        }

        if let owner = externalOwner?(key) ?? (externalOwner == nil ? Self.defaultItemOwner(for: key) : nil) {
            throw FeatureKeywordError.conflict(owner: owner)
        }

        custom[id.rawValue, default: []].append(word)
        persist()
        return word
    }

    public func remove(_ word: String, from id: ToolID) {
        let key = word.lowercased()
        guard var list = custom[id.rawValue] else { return }
        list.removeAll { $0.lowercased() == key }
        if list.isEmpty {
            custom.removeValue(forKey: id.rawValue)
        } else {
            custom[id.rawValue] = list
        }
        persist()
    }

    public func clearCustom(for id: ToolID) {
        guard custom.removeValue(forKey: id.rawValue) != nil else { return }
        persist()
    }

    private static func defaultItemOwner(for key: String) -> String? {
        if let snippet = SnippetStore.shared.snippets.first(where: { $0.keyword.lowercased() == key }) {
            return L10n.Features.Keywords.snippetOwner(snippet.title)
        }
        if let link = QuicklinkStore.shared.links.first(where: { $0.keyword.lowercased() == key }) {
            return L10n.Features.Keywords.quicklinkOwner(link.title)
        }
        return nil
    }

    private func load() {
        guard let data = blob.load(),
              let decoded = try? JSONDecoder().decode([String: [String]].self, from: data) else {
            return
        }
        custom = decoded
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(custom) else { return }
        _ = blob.save(data)
    }
}

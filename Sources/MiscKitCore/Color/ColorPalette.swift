import Foundation

/// 一块有名字的颜色。名字是这个功能的一半 —— 中国传统色与日本传统色的价值就在"松花""萌葱"这些叫法上，
/// 只留色值等于把色板退化成 849 个随机方块。
public struct PaletteSwatch: Identifiable, Hashable, Sendable {
    public let name: String
    /// 日文假名或所属节气，给搜索与副标题用；没有就是空串
    public let note: String
    public let hex: String
    public let value: ColorValue

    public var id: String { "\(name)|\(hex)" }

    public init(name: String, note: String = "", hex: String, value: ColorValue) {
        self.name = name
        self.note = note
        self.hex = hex
        self.value = value
    }
}

/// 中国色按节气分组：24 个节气 × 16 色 = 384 色。
public struct PaletteTerm: Identifiable, Hashable, Sendable {
    public let term: String
    public let colors: [PaletteSwatch]
    public var id: String { term }

    public init(term: String, colors: [PaletteSwatch]) {
        self.term = term
        self.colors = colors
    }
}

/// 日本传统色按五十音行分组：あ行 / か行 / … / わ行，共十行；无假名的归入末尾「他行」。
public struct KanaRow: Identifiable, Hashable, Sendable {
    public let lead: String
    public let colors: [PaletteSwatch]

    public var id: String { lead }
    public var name: String { L10n.Color.kanaRow(lead) }

    public init(lead: String, colors: [PaletteSwatch]) {
        self.lead = lead
        self.colors = colors
    }
}

/// 色板数据。随 `Resources/ColorPalettes.json` 一起发，不联网、不落用户目录。
///
/// 数据来自 uTools「颜色助手」那份色板（中国 384 色 / 日本 465 色 / 382 组渐变），
/// 这里是脱掉它的界面、只留名字与色值的版本。
public struct ColorPaletteData: Sendable {
    public let china: [PaletteTerm]
    public let japan: [PaletteSwatch]
    public let gradients: [[ColorValue]]
    /// 日本色按五十音行分好的十组，打开日本色页直接用。
    public let kanaRows: [KanaRow]

    public var chineseColorCount: Int { china.reduce(0) { $0 + $1.colors.count } }
    public var isLoaded: Bool { !china.isEmpty && !japan.isEmpty }

    public init(china: [PaletteTerm], japan: [PaletteSwatch], gradients: [[ColorValue]]) {
        self.china = china
        self.japan = japan
        self.gradients = gradients
        self.kanaRows = Self.groupKana(japan)
    }

    private static let kanaTable: [(lead: String, chars: String)] = [
        ("あ", "あいうえお"),
        ("か", "かきくけこがぎぐげご"),
        ("さ", "さしすせそざじずぜぞ"),
        ("た", "たちつてとだぢづでど"),
        ("な", "なにぬねの"),
        ("は", "はひふへほばびぶべぼぱぴぷぺぽ"),
        ("ま", "まみむめも"),
        ("や", "やゆよ"),
        ("ら", "らりるれろ"),
        ("わ", "わをん"),
    ]

    /// 按假名首字落进五十音行，保持「あ→わ」的固定顺序；对不上行的（数据里没有）归到末尾「他」。
    private static func groupKana(_ japan: [PaletteSwatch]) -> [KanaRow] {
        var buckets: [String: [PaletteSwatch]] = [:]
        var others: [PaletteSwatch] = []
        for swatch in japan {
            let first = swatch.note.first.map(String.init) ?? ""
            if let lead = kanaTable.first(where: { $0.chars.contains(first) })?.lead {
                buckets[lead, default: []].append(swatch)
            } else {
                others.append(swatch)
            }
        }
        var rows = kanaTable.compactMap { lead, _ in
            buckets[lead].map { KanaRow(lead: lead, colors: $0) }
        }
        if !others.isEmpty {
            rows.append(KanaRow(lead: "他", colors: others))
        }
        return rows
    }

    public static let shared: ColorPaletteData = load()

    /// 全量名字检索。空词返回原名次，不重排。
    public func search(_ text: String) -> (china: [PaletteTerm], japan: [PaletteSwatch], gradients: [[ColorValue]]) {
        let term = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !term.isEmpty else { return (china, japan, gradients) }
        let chinaMatches = china.compactMap { group -> PaletteTerm? in
            let hits = group.colors.filter { $0.matches(term) }
            return hits.isEmpty ? nil : PaletteTerm(term: group.term, colors: hits)
        }
        let japanMatches = japan.filter { $0.matches(term) }
        let gradientMatches = gradients.filter { gradient in
            gradient.contains { $0.hexString.lowercased().contains(term) }
        }
        return (chinaMatches, japanMatches, gradientMatches)
    }

    private struct Payload: Decodable {
        struct Term: Decodable {
            let term: String
            let colors: [Entry]
        }
        struct Entry: Decodable {
            let name: String
            let hex: String
            let kana: String?
        }
        let china: [Term]
        let japan: [Entry]
        let gradients: [[String]]
    }

    private static func load() -> ColorPaletteData {
        guard let url = Bundle.module.url(forResource: "ColorPalettes", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let payload = try? JSONDecoder().decode(Payload.self, from: data) else {
            return ColorPaletteData(china: [], japan: [], gradients: [])
        }
        let china = payload.china.map { group in
            PaletteTerm(term: group.term, colors: group.colors.compactMap { entry in
                guard let value = ColorValue(hex: entry.hex) else { return nil }
                return PaletteSwatch(name: entry.name, note: group.term, hex: value.hexString, value: value)
            })
        }
        let japan = payload.japan.compactMap { entry -> PaletteSwatch? in
            guard let value = ColorValue(hex: entry.hex) else { return nil }
            return PaletteSwatch(name: entry.name, note: entry.kana ?? "", hex: value.hexString, value: value)
        }
        let gradients = payload.gradients.map { $0.compactMap(ColorValue.init(hex:)) }.filter { $0.count >= 2 }
        return ColorPaletteData(china: china, japan: japan, gradients: gradients)
    }
}

extension PaletteSwatch {
    /// 名字、假名/节气、色值三路都能搜到：`松花`、`まつはな`、`#FFEE6F`。
    func matches(_ term: String) -> Bool {
        name.lowercased().contains(term)
            || note.lowercased().contains(term)
            || hex.lowercased().contains(term)
    }
}
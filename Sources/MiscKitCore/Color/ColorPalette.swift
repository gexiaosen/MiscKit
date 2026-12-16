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

/// 二十四节气的色板按节气分组：24 个节气 × 16 色 = 384 色。
public struct PaletteTerm: Identifiable, Hashable, Sendable {
    public let term: String
    public let colors: [PaletteSwatch]
    public var id: String { term }

    public init(term: String, colors: [PaletteSwatch]) {
        self.term = term
        self.colors = colors
    }
}

/// 色板数据。随 `Resources/ColorPalettes.json` 一起发，不联网、不落用户目录。
///
/// 节气 384 色与日本 465 色、382 组渐变来自 uTools「颜色助手」那份色板；
/// 传统色 526 色是不在二十四节气里的那套中国古典色（乳白、杏仁黄、朱红……）。
/// 这里是脱掉界面、只留名字与色值的版本。
public struct ColorPaletteData: Sendable {
    public let china: [PaletteTerm]
    public let traditional: [PaletteSwatch]
    public let japan: [PaletteSwatch]
    public let gradients: [[ColorValue]]
    public var chineseColorCount: Int { china.reduce(0) { $0 + $1.colors.count } }
    public var isLoaded: Bool { !china.isEmpty && !traditional.isEmpty && !japan.isEmpty }

    public init(china: [PaletteTerm], traditional: [PaletteSwatch] = [], japan: [PaletteSwatch], gradients: [[ColorValue]]) {
        self.china = china
        self.traditional = traditional
        self.japan = japan
        self.gradients = gradients
    }

    public static let shared: ColorPaletteData = load()

    /// 全量名字检索。空词返回原名次，不重排。
    public func search(_ text: String) -> (china: [PaletteTerm],
                                           traditional: [PaletteSwatch],
                                           japan: [PaletteSwatch],
                                           gradients: [[ColorValue]]) {
        let term = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !term.isEmpty else { return (china, traditional, japan, gradients) }
        let chinaMatches = china.compactMap { group -> PaletteTerm? in
            let hits = group.colors.filter { $0.matches(term) }
            return hits.isEmpty ? nil : PaletteTerm(term: group.term, colors: hits)
        }
        let traditionalMatches = traditional.filter { $0.matches(term) }
        let japanMatches = japan.filter { $0.matches(term) }
        let gradientMatches = gradients.filter { gradient in
            gradient.contains { $0.hexString.lowercased().contains(term) }
        }
        return (chinaMatches, traditionalMatches, japanMatches, gradientMatches)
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
        let traditional: [Entry]
        let japan: [Entry]
        let gradients: [[String]]
    }

    private static func load() -> ColorPaletteData {
        guard let url = Bundle.module.url(forResource: "ColorPalettes", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let payload = try? JSONDecoder().decode(Payload.self, from: data) else {
            return ColorPaletteData(china: [], traditional: [], japan: [], gradients: [])
        }
        let china = payload.china.map { group in
            PaletteTerm(term: group.term, colors: group.colors.compactMap { entry in
                guard let value = ColorValue(hex: entry.hex) else { return nil }
                return PaletteSwatch(name: entry.name, note: group.term, hex: value.hexString, value: value)
            })
        }
        let traditional = payload.traditional.compactMap { entry -> PaletteSwatch? in
            guard let value = ColorValue(hex: entry.hex) else { return nil }
            return PaletteSwatch(name: entry.name, note: "", hex: value.hexString, value: value)
        }
        let japan = payload.japan.compactMap { entry -> PaletteSwatch? in
            guard let value = ColorValue(hex: entry.hex) else { return nil }
            return PaletteSwatch(name: entry.name, note: entry.kana ?? "", hex: value.hexString, value: value)
        }
        let gradients = payload.gradients.map { $0.compactMap(ColorValue.init(hex:)) }.filter { $0.count >= 2 }
        return ColorPaletteData(china: china, traditional: traditional, japan: japan, gradients: gradients)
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
import Foundation
import Testing

@testable import MiscKitCore

@Suite("色彩：色值解析、换算与色板")
struct ColorTests {
    @Test("十六进制三种长度都能认，短写法按位展开")
    func parsesHex() throws {
        let long = try #require(ColorValue(text: "#3A7BD5"))
        #expect(abs(long.red - 0x3A / 255.0) < 0.001)
        #expect(abs(long.green - 0x7B / 255.0) < 0.001)
        #expect(abs(long.blue - 0xD5 / 255.0) < 0.001)

        let short = try #require(ColorValue(text: "#fff"))
        #expect(short == .white)

        let noHash = try #require(ColorValue(text: "3A7BD5"))
        #expect(noHash.hexString == "#3A7BD5")

        let withAlpha = try #require(ColorValue(text: "#3A7BD580"))
        #expect(abs(withAlpha.alpha - 0x80 / 255.0) < 0.01)
        #expect(withAlpha.hexStringWithAlpha.hasSuffix("80"))
    }

    @Test("rgb() 与 hsl() 的括号写法，以及分号这类尾巴")
    func parsesFunctionalNotation() throws {
        let rgb = try #require(ColorValue(text: "rgb(58, 123, 213);"))
        #expect(rgb.hexString == "#3A7BD5")

        let rgba = try #require(ColorValue(text: "rgba(58,123,213,0.5)"))
        #expect(abs(rgba.alpha - 0.5) < 0.001)

        // hsl(210, 60%, 40%) ≈ #2966A3
        let hsl = try #require(ColorValue(text: "hsl(210, 60%, 40%)"))
        #expect(hsl.hexString == "#2966A3")

        #expect(ColorValue(text: "色彩") == nil, "普通文字不该被当成颜色")
        #expect(ColorValue(text: "abc") == nil, "三个字母不是十六进制短写")
        #expect(ColorValue(text: "") == nil)
    }

    @Test("各档换算互相自洽：HSL 回填到 HEX 不漂")
    func formatsRoundTrip() throws {
        let value = try #require(ColorValue(hex: "#E6B422"))
        let (h, s, l) = value.hslParts
        let back = ColorValue(hue: h, saturation: s, lightness: l)
        #expect(abs(back.red - value.red) < 0.004)
        #expect(abs(back.green - value.green) < 0.004)
        #expect(abs(back.blue - value.blue) < 0.004)

        #expect(value.rgbString == "rgb(230, 180, 34)")
        #expect(value.hslString.hasPrefix("hsl("))
        #expect(value.hsvString.hasPrefix("hsv("))
        #expect(value.cmykString.hasPrefix("cmyk("))
        #expect(value.labString.hasPrefix("lab("))
    }

    @Test("对比度：黑白之间 21:1，同色 1:1")
    func contrastMatchesWCAGAnchor() {
        let ratio = ColorValue.white.contrast(with: .black)
        #expect(abs(ratio - 21) < 0.01)
        #expect(abs(ColorValue.white.contrast(with: .white) - 1) < 0.001)

        // 浅色上压黑字、深色上压白字
        #expect(ColorValue(hex: "#F6E58D")?.readsBetterWithDarkText == true)
        #expect(ColorValue(hex: "#0B1F33")?.readsBetterWithDarkText == false)
    }

    @Test("转色相 180° 再转回来还是原色")
    func hueRotationIsStable() throws {
        let value = try #require(ColorValue(hex: "#38B48B"))
        #expect(value.rotated(by: 180).rotated(by: 180).hexString == value.hexString)
        #expect(value.rotated(by: 180).hexString != value.hexString)
    }

    @Test("色板随包发出：节气 384 色 / 传统色 526 色 / 日本 465 色 / 382 组渐变")
    func paletteShipsWithTheBundle() {
        let palette = ColorPaletteData.shared
        #expect(palette.china.count == 24, "二十四节气应各有一组")
        #expect(palette.chineseColorCount == 384)
        // 传统色：不在二十四节气里的那套中国古典色，526 色整整齐齐，名字不重、色值不重
        #expect(palette.traditional.count == 526)
        #expect(Set(palette.traditional.map(\.name)).count == 526)
        #expect(Set(palette.traditional.map(\.hex)).count == 526)
        // 名字里不留繁体/日文写法
        #expect(palette.traditional.allSatisfy { !$0.name.contains("筍") && !$0.name.contains("榲") })
        #expect(palette.japan.count == 465)
        #expect(palette.gradients.count >= 380, "渐变组少了：\(palette.gradients.count)")
        #expect(palette.china.first?.term == "立春")
        // 每个色都必须真的解成了色值，解析失败的条目在 loading 时已经被丢掉，数量会少
        #expect(palette.china.allSatisfy { group in group.colors.allSatisfy { $0.hex.hasPrefix("#") } })
    }

    @Test("色板检索：名字、假名、色值三路都通")
    func paletteSearchCoversNameNoteAndHex() {
        let palette = ColorPaletteData.shared
        let byName = palette.search("松花")
        #expect(byName.china.contains { $0.colors.contains { $0.name == "松花" } })

        let byHex = palette.search("#38B48B")
        #expect(byHex.japan.contains { $0.name == "翡翠色" })

        // 传统色也走同一套检索
        let traditional = palette.search("胭脂红")
        #expect(traditional.traditional.contains { $0.hex == "#F03F24" })

        let empty = palette.search("   ")
        #expect(empty.china.count == palette.china.count)
        #expect(empty.traditional.count == palette.traditional.count)
    }

    @Test("收藏只认色值本身，重复收藏不再叠一条")
    @MainActor
    func favoritesDoNotDuplicate() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("misckit-color-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ColorStore(storage: FeatureStorage(id: .color, directory: dir))
        let value = try #require(ColorValue(hex: "#3A7BD5"))

        #expect(store.toggle(value) == true)
        #expect(store.contains(value))
        #expect(store.favorites.count == 1)

        // 换一种写法进来还是同一格：认色值，不认字符串
        let same = try #require(ColorValue(text: "rgb(58,123,213)"))
        #expect(store.contains(same))
        #expect(store.toggle(same) == false)
        #expect(!store.contains(value))
    }

    @Test("旧 UserDefaults 收藏一次性迁入 Features/color 并删旧键")
    @MainActor
    func favoritesMigrateFromLegacyDefaults() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("misckit-color-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let suite = "misckit-color-tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["#3A7BD5", "#123456"], forKey: "color.favorites.v1")

        let storage = FeatureStorage(id: .color, directory: dir)
        let store = ColorStore(storage: storage, legacyDefaults: defaults)
        #expect(store.favorites.map(\.hexString) == ["#3A7BD5", "#123456"])
        #expect(defaults.object(forKey: "color.favorites.v1") == nil)
        #expect(FileManager.default.fileExists(atPath: storage.file("favorites.json").path))

        // 文件已存在：旧键再来也不覆盖，也不会被删。
        defaults.set(["#FFFFFF"], forKey: "color.favorites.v1")
        let reopened = ColorStore(storage: storage, legacyDefaults: defaults)
        #expect(reopened.favorites.map(\.hexString) == ["#3A7BD5", "#123456"])
        #expect(defaults.object(forKey: "color.favorites.v1") != nil)
    }

    @Test("节气：今天落在哪一格，跨年也不出错")
    func solarTermMatchesToday() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        func day(_ m: Int, _ d: Int) -> Date {
            calendar.date(from: DateComponents(year: 2026, month: m, day: d))!
        }
        #expect(SolarTermInfo.current(on: day(12, 15), calendar: calendar).name == "大雪")
        #expect(SolarTermInfo.current(on: day(12, 22), calendar: calendar).name == "冬至")
        #expect(SolarTermInfo.current(on: day(2, 4), calendar: calendar).name == "立春")
        // 1 月 6 日之前还属于上一轮的冬至
        #expect(SolarTermInfo.current(on: day(1, 3), calendar: calendar).name == "冬至")
        #expect(SolarTermInfo.current(on: day(1, 6), calendar: calendar).name == "小寒")

        #expect(SolarTermInfo.all.count == 24)
        #expect(Set(SolarTermInfo.all.map(\.name)).count == 24)
        for season in SolarTermInfo.Season.allCases {
            #expect(SolarTermInfo.all.filter { $0.season == season }.count == 6)
        }
    }

    @Test("节气的名字与色板分组一一对得上")
    func termsLineUpWithPalette() {
        let paletteTerms = ColorPaletteData.shared.china.map(\.term)
        #expect(paletteTerms == SolarTermInfo.all.map(\.name))
    }

    @Test("日本色名都是中文简体：没有假名，也没有常见繁体/日文字形")
    func japanNamesAreSimplifiedChinese() {
        let japan = ColorPaletteData.shared.japan
        let hasKana = japan.filter { swatch in
            swatch.name.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) }
        }
        #expect(hasKana.isEmpty, "色名里还有假名：\(hasKana.map(\.name))")

        let nonSimplified = CharacterSet(charactersIn: "櫻緋鐵淺蔥紺藍綠紅黒戶鉄桜葉鳶鶯蘇濃橋長雲鬱黃間關圖圓藥樂")
        let leftovers = japan.filter { swatch in
            swatch.name.unicodeScalars.contains { nonSimplified.contains($0) }
        }
        #expect(leftovers.isEmpty, "色名里还有繁体/日文写法：\(leftovers.map(\.name))")
    }

    @Test("两条入口：说「色典」进得去，敲一个色值也进得去")
    @MainActor
    func toolMatchesKeywordAndRawValue() {
        let tool = ColorTool()
        let keywordHit = tool.triggers.compactMap { $0.match(MatchInput(text: "色典")) }.max { $0.score < $1.score }
        #expect(keywordHit != nil)
        // 老词「色彩」仍然认
        #expect(tool.triggers.contains { $0.match(MatchInput(text: "色彩")) != nil })

        let valueHit = tool.triggers.compactMap { $0.match(MatchInput(text: "#3A7BD5")) }
        #expect(valueHit.contains { $0.score == 70 })

        // 半个色值不该抢应用名
        #expect(tool.triggers.allSatisfy { $0.match(MatchInput(text: "3A7")) == nil })

        let rows = tool.results(for: MatchInput(text: "#3A7BD5"), hit: MatchHit(score: 70))
        #expect(rows.first?.title.contains("#3A7BD5") == true)
        #expect(rows.first?.action.isOpenTool == true)
    }
}

private extension ToolAction {
    var isOpenTool: Bool {
        if case .openTool = self { return true }
        return false
    }
}
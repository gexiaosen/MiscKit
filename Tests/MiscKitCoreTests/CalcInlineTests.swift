import Foundation
import Testing

@testable import MiscKitCore

@Suite("启动器即时计算")
struct CalcInlineTests {
    private func result(_ text: String, scale: CalcScale = .two,
                        grouping: Bool = true) -> CalcInlineResult? {
        CalcInline.result(for: text, scale: scale, grouping: grouping)
    }

    @Test("完整算式复用稿纸求值：优先级、括号与函数")
    func evaluatesCompleteExpressions() throws {
        let basic = try #require(result("1+2*3"))
        #expect(basic.expression == "1+2*3")
        #expect(basic.value == Decimal(7))
        #expect(basic.formatted == "7")

        let spaced = try #require(result("  max(1,2) + sqrt(16) "))
        #expect(spaced.formatted == "6")

        let decimal = try #require(result("0.1+0.2", scale: .two))
        #expect(decimal.formatted == "0.30")
        #expect(result("0.1+0.2", scale: .zero)?.formatted == "0")
        #expect(result("0.1+0.2", scale: .four)?.formatted == "0.3000")
    }

    @Test("尊重千分位偏好，整数永远不带小数位")
    func respectsGroupingAndScale() throws {
        #expect(result("1000*2", scale: .two, grouping: true)?.formatted == "2,000")
        #expect(result("1000*2", scale: .two, grouping: false)?.formatted == "2000")
        #expect(result("1+2", scale: .four, grouping: true)?.formatted == "3")
    }

    @Test("纯数字不抢搜索，等号前缀可强制计算")
    func pureNumbersNeedExplicitForce() throws {
        #expect(result("2026") == nil)
        #expect(result("3.14") == nil)
        let forced = try #require(result("=2026"))
        #expect(forced.expression == "2026")
        #expect(forced.formatted == "2,026")
    }

    @Test("日期样式默认不触发，等号前缀可强制按减法算")
    func dateLikeInputIsNotHijacked() throws {
        #expect(result("2026-12-26") == nil)
        #expect(result("2026/12/26") == nil)
        #expect(result("2026.12.26") == nil)
        let forced = try #require(result("=2026-12-26"))
        #expect(forced.value == Decimal(1988))
        #expect(result("=2026/12/26") != nil)
    }

    @Test("回车带到下一行的结果不带千分位，能直接继续参与运算")
    func carriedResultIsPlainNumeric() throws {
        #expect(CalcInline.carriedResult(for: "1+2*3", scale: .two) == "7")
        #expect(CalcInline.carriedResult(for: "1000*2", scale: .two) == "2000")
        #expect(CalcInline.carriedResult(for: "1/4", scale: .two) == "0.25")
        #expect(CalcInline.carriedResult(for: "10/3", scale: .two) == "3.33")
        #expect(CalcInline.carriedResult(for: "1/4", scale: .zero) == "0")
        #expect(CalcInline.carriedResult(for: "1+", scale: .two) == nil)
        #expect(CalcInline.carriedResult(for: "", scale: .two) == nil)
        #expect(CalcInline.carriedResult(for: "1/0", scale: .two) == nil)
        let carried = try #require(CalcInline.carriedResult(for: "1000*2", scale: .two))
        #expect(CalcInline.carriedResult(for: "\(carried)+5", scale: .two) == "2005")
    }

    @Test("未完成、无效、纯文字、空串和超长串都不出结果")
    func rejectsIncompleteAndInvalidInput() {
        #expect(result("") == nil)
        #expect(result("   ") == nil)
        #expect(result("=") == nil)
        #expect(result("=   ") == nil)
        #expect(result("1+") == nil)
        #expect(result("(1+2") == nil)
        #expect(result("hello") == nil)
        #expect(result("calc") == nil)
        #expect(result("1/0") == nil)
        #expect(result("1+" + String(repeating: "0", count: CalcInline.maxExpressionLength)) == nil)
        #expect(result("=" + String(repeating: " ", count: CalcInline.maxExpressionLength + 1)) == nil)
    }
}

@MainActor
private final class InlineCalcFixture {
    let directory: URL

    init() {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("misckit-calc-inline-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func makeStore() -> CalcStore {
        CalcStore(storage: FeatureStorage(id: .calc, directory: directory))
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: directory)
    }
}

@MainActor
private func makeInlineCalcStore() -> (store: CalcStore, fixture: InlineCalcFixture) {
    let fixture = InlineCalcFixture()
    return (fixture.makeStore(), fixture)
}

@MainActor
@Suite("稿纸：从启动器记入")
struct CalcLauncherAppendTests {
    @Test("没有稿纸时新建一张，追加原式并留好下一空行")
    func createsSheetWhenEmpty() throws {
        let (store, fixture) = makeInlineCalcStore()
        defer { fixture.cleanup() }
        #expect(store.sheets.isEmpty)

        let next = try #require(store.appendFromLauncher("  1+2  "))
        #expect(store.sheets.count == 1)
        #expect(store.selectedSheet?.rows.map(\.expression) == ["1+2", ""])
        #expect(store.selectedSheet?.rows.last?.id == next.id)
        #expect(next.expression.isEmpty)
        #expect(try fixture.makeStore().selectedSheet?.rows.map(\.expression) == ["1+2", ""])
    }

    @Test("连续记入只保留一条末尾空行，重复原式不重复追加")
    func appendsAndDeduplicates() throws {
        let (store, fixture) = makeInlineCalcStore()
        defer { fixture.cleanup() }
        _ = store.appendFromLauncher("1+2")
        let second = try #require(store.appendFromLauncher("3+4"))
        _ = store.appendFromLauncher("3+4")
        _ = store.appendFromLauncher("")
        _ = store.appendFromLauncher("   ")

        #expect(store.selectedSheet?.rows.map(\.expression) == ["1+2", "3+4", ""])
        let reopened = fixture.makeStore()
        #expect(reopened.selectedSheet?.rows.map(\.expression) == ["1+2", "3+4", ""])
        #expect(reopened.selectedSheet?.rows.last?.id != second.id)
    }

    @Test("启动器带入算式：落到算式行并留好下一空行，重复同式不重复追加")
    func openFromLauncherFocusesExpressionRow() throws {
        let (store, fixture) = makeInlineCalcStore()
        defer { fixture.cleanup() }
        let row = try #require(store.openFromLauncher("  1+2  "))
        #expect(row.expression == "1+2")
        #expect(store.selectedSheet?.rows.map(\.expression) == ["1+2", ""])
        #expect(store.selectedSheet?.rows.first?.id == row.id)

        let same = try #require(store.openFromLauncher("1+2"))
        #expect(same.id == row.id)
        #expect(store.selectedSheet?.rows.map(\.expression) == ["1+2", ""])

        let second = try #require(store.openFromLauncher("3*4"))
        #expect(second.expression == "3*4")
        #expect(store.selectedSheet?.rows.map(\.expression) == ["1+2", "3*4", ""])
        #expect(try fixture.makeStore().selectedSheet?.rows.map(\.expression) == ["1+2", "3*4", ""])
    }

    @Test("当前稿纸已归档时落到首个在用稿纸，全归档时新建")
    func avoidsArchivedSelectedSheet() throws {
        let (store, fixture) = makeInlineCalcStore()
        defer { fixture.cleanup() }
        let first = store.newSheet(date: Date(timeIntervalSince1970: 1_000))
        let second = store.newSheet(date: Date(timeIntervalSince1970: 2_000))
        store.setArchived(second, true)
        #expect(store.selectedSheetID == second)

        _ = store.appendFromLauncher("8*8")
        #expect(store.selectedSheetID == first)
        #expect(store.selectedSheet?.rows.map(\.expression) == ["8*8", ""])
        #expect(store.sheets.first(where: { $0.id == second })?.rows.count == 1)

        store.setArchived(first, true)
        _ = store.appendFromLauncher("9*9")
        #expect(store.sheets.count == 3)
        #expect(store.selectedSheet?.archived == false)
        #expect(store.selectedSheet?.rows.map(\.expression) == ["9*9", ""])
    }
}

@MainActor
@Suite("计算器工具：即时计算结果行")
struct CalcToolInlineTests {
    private func results(_ text: String) -> [ToolResult] {
        CalcTool().results(for: MatchInput(text: text), hit: MatchHit(score: 88))
    }

    @Test("完整算式只给稿纸入口：回车把算式带入稿纸，不在启动器直接显示结果")
    func formulaEntryRow() throws {
        let rows = results("1+2*3")
        #expect(rows.count == 1)
        let row = try #require(rows.first)
        #expect(row.key == "calc:formula")
        #expect(row.title == L10n.Tools.Calc.inlineSource)
        #expect(row.subtitle == L10n.Tools.Calc.formulaSubtitle)
        #expect(row.source == L10n.Tools.Calc.titleRow)
        #expect(row.trailingText == nil)
        guard case .openCalc(let expression) = row.action else {
            Issue.record("公式入口应把算式带入稿纸")
            return
        }
        #expect(expression == "1+2*3")
    }

    @Test("关键词只给打开稿纸入口；普通文字不伪造结果")
    func keywordOnlyAndPlainText() throws {
        let openRows = results(L10n.effectiveLanguage == .en ? "calc" : "稿纸")
        #expect(openRows.map(\.key) == ["calc:open"])
        guard case .openTool(let toolID) = try #require(openRows.first).action else {
            Issue.record("关键词命中应打开稿纸工作区")
            return
        }
        #expect(toolID == .calc)

        #expect(results("hello").isEmpty)
        #expect(results("2026-12-26").isEmpty)

        let forcedRows = results("=2026-12-26")
        #expect(forcedRows.map(\.key) == ["calc:formula"])
        guard case .openCalc(let forcedExpression) = try #require(forcedRows.first).action else {
            Issue.record("= 前缀应强制按算式带入稿纸")
            return
        }
        #expect(forcedExpression == "2026-12-26")
    }
}
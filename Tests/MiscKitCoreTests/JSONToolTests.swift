import Foundation
import Testing

@testable import MiscKitCore

@Suite("JSON 工具")
struct JSONToolTests {
    @Test("格式化保留键序并缩进两格")
    func formatPreservesKeyOrder() throws {
        let input = #"{"b":1,"a":{"z":true,"y":[1,"x"]}}"#
        let output = try #require(JSONToolkit.format(input).output)
        #expect(output == """
        {
          "b": 1,
          "a": {
            "z": true,
            "y": [
              1,
              "x"
            ]
          }
        }
        """)
    }

    @Test("压缩去掉全部结构空白，字符串里的空格保留")
    func minify() throws {
        let input = "{\n  \"a\": \"hello world\",\n  \"b\": [ 1, 2 ]\n}"
        #expect(try #require(JSONToolkit.minify(input).output) == #"{"a":"hello world","b":[1,2]}"#)
    }

    @Test("空对象与空数组")
    func emptyContainers() throws {
        #expect(try #require(JSONToolkit.format("{}").output) == "{}")
        #expect(try #require(JSONToolkit.format("[]").output) == "[]")
        #expect(try #require(JSONToolkit.format(#"{"a":{},"b":[]}"#).output)
            == "{\n  \"a\": {},\n  \"b\": []\n}")
    }

    @Test("字符串转义原样保留，不改变字面量")
    func preservesStringLiteral() throws {
        let input = #"{"s":"a\"b\n\u4e2d"}"#
        let output = try #require(JSONToolkit.format(input).output)
        #expect(output.contains(#""a\"b\n\u4e2d""#))
        #expect(try #require(JSONToolkit.minify(input).output) == input)
    }

    @Test("错误带行列：第二行缺值")
    func errorLineAndColumn() {
        let result = JSONToolkit.format("{\n  \"a\":\n}")
        guard case .failure(let error) = result else {
            Issue.record("应该解析失败")
            return
        }
        #expect(error.line == 3)
        #expect(error.column == 1)
    }

    @Test("空输入、多余内容、错误数字都失败")
    func invalidInputs() {
        #expect(JSONToolkit.format("   ").error?.kind == .empty)
        #expect(JSONToolkit.format("{} trailing").error?.kind == .trailingContent)
        #expect(JSONToolkit.format("01").error?.kind == .invalidNumber)
        #expect(JSONToolkit.format("[1,]").error?.kind == .unexpectedCharacter("]"))
        #expect(JSONToolkit.format("\"unterminated").error?.kind == .unterminatedString)
    }

    @Test("转义与去转义往返")
    func escapeRoundTrip() throws {
        let original = "第一行\n\"quoted\" \\ tab\t"
        let escaped = try #require(JSONToolkit.escape(original).output)
        #expect(escaped == "\"第一行\\n\\\"quoted\\\" \\\\ tab\\t\"")
        #expect(try #require(JSONToolkit.unescape(escaped).output) == original)
    }

    @Test("去转义支持松散文本与占位 Unicode 代理对")
    func unescapeLoose() throws {
        #expect(try #require(JSONToolkit.unescape(#"line1\nline2"#).output) == "line1\nline2")
        #expect(try #require(JSONToolkit.unescape(#"{\"a\":1}"#).output) == #"{"a":1}"#)
        #expect(try #require(JSONToolkit.unescape(#"\u4e2d\u6587"#).output) == "中文")
        #expect(try #require(JSONToolkit.unescape(#"\uD83D\uDE00"#).output) == "😀")
    }

    @Test("转 TypeScript：嵌套对象与对象数组")
    func typescript() throws {
        let input = """
        {
          "name": "MiscKit",
          "count": 3,
          "active": true,
          "note": null,
          "tags": ["a", "b"],
          "owner": {"first-name": "Eason", "age": 30},
          "items": [{"id": 1, "title": "x"}, {"id": 2, "title": "y"}]
        }
        """
        let output = try #require(JSONToolkit.toTypeScript(input).output)
        #expect(output.contains("export interface Root {"))
        #expect(output.contains("  name: string;"))
        #expect(output.contains("  count: number;"))
        #expect(output.contains("  active: boolean;"))
        #expect(output.contains("  note: null;"))
        #expect(output.contains("  tags: string[];"))
        #expect(output.contains("  owner: Owner;"))
        #expect(output.contains("  items: Item[];"))
        #expect(output.contains("export interface Owner {"))
        #expect(output.contains("  \"first-name\": string;"))
        #expect(output.contains("export interface Item {"))
        #expect(output.hasPrefix("export interface Root {"))
    }

    @Test("转 TypeScript：根数组与标量")
    func typescriptRoots() throws {
        #expect(try #require(JSONToolkit.toTypeScript(#"{"a": 1}"#).output).contains("export interface Root"))
        #expect(try #require(JSONToolkit.toTypeScript("[1, 2]").output).hasPrefix("export type Root = number[];"))
        #expect(try #require(JSONToolkit.toTypeScript("\"hi\"").output) == "export type Root = string;\n")
        #expect(JSONToolkit.toTypeScript("{bad").error != nil)
    }

    @Test("JSONTool：关键词与粘贴 JSON 两条入口都进工作区")
    @MainActor
    func toolRouting() throws {
        let tool = JSONTool()
        let keyword = try #require(tool.triggers[0].match(MatchInput(text: "json")))
        let rows = tool.results(for: MatchInput(text: "json"), hit: keyword)
        #expect(rows.count == 1)
        if case .openTool(let id) = rows[0].action { #expect(id == .json) } else { Issue.record("应打开 JSON 工作区") }

        let pasted = #"{"a":1}"#
        let hit = try #require(tool.triggers[1].match(MatchInput(text: pasted)))
        let detected = tool.results(for: MatchInput(text: pasted), hit: hit)
        #expect(detected.count == 1)
        if case .openTool(let id) = detected[0].action { #expect(id == .json) } else { Issue.record("应打开 JSON 工作区") }

        #expect(JSONTool.payload(from: #"json {"a":1}"#) == #"{"a":1}"#)
        #expect(JSONTool.payload(from: pasted) == pasted)
        #expect(JSONTool.payload(from: "json") == "")
        #expect(tool.results(for: MatchInput(text: "not json"), hit: MatchHit(score: 40)) .isEmpty)
    }
}
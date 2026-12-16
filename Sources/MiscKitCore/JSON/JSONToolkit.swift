import Foundation

/// JSON 解析错误。位置是 1 起始的行号/列号；`kind` 给测试与本地化文案共用。
public struct JSONParseError: Error, Equatable, Sendable, LocalizedError {
    public enum Kind: Equatable, Sendable {
        case empty
        case unexpectedCharacter(String)
        case unexpectedToken(String)
        case unterminatedString
        case invalidEscape
        case invalidNumber
        case trailingContent
        case tooDeep
    }

    public let kind: Kind
    public let line: Int
    public let column: Int

    public init(kind: Kind, line: Int, column: Int) {
        self.kind = kind
        self.line = line
        self.column = column
    }

    public var errorDescription: String? {
        switch kind {
        case .empty: return L10n.JSON.Error.empty
        case .unexpectedCharacter(let ch): return L10n.JSON.Error.unexpectedCharacter(ch)
        case .unexpectedToken(let token): return L10n.JSON.Error.unexpectedToken(token)
        case .unterminatedString: return L10n.JSON.Error.unterminatedString
        case .invalidEscape: return L10n.JSON.Error.invalidEscape
        case .invalidNumber: return L10n.JSON.Error.invalidNumber
        case .trailingContent: return L10n.JSON.Error.trailingContent
        case .tooDeep: return L10n.JSON.Error.tooDeep
        }
    }
}

public enum JSONResult: Equatable, Sendable {
    case success(String)
    case failure(JSONParseError)

    public var output: String? {
        if case .success(let text) = self { return text }
        return nil
    }

    public var error: JSONParseError? {
        if case .failure(let error) = self { return error }
        return nil
    }
}

/// 纯函数 JSON 工具：格式化 / 压缩 / 转义 / 去转义 / 转 TypeScript。
/// 自己写递归下降而不是 `JSONSerialization`：键序不能丢，错误要能指到行列。
public enum JSONToolkit {
    public enum Mode: String, CaseIterable, Sendable {
        case format
        case minify
        case escape
        case unescape
        case typescript
    }

    public static func transform(_ text: String, mode: Mode) -> JSONResult {
        switch mode {
        case .format: return format(text)
        case .minify: return minify(text)
        case .escape: return escape(text)
        case .unescape: return unescape(text)
        case .typescript: return toTypeScript(text)
        }
    }

    public static func format(_ text: String) -> JSONResult {
        mapped(parseResult(text)) { render($0, pretty: true) }
    }

    public static func minify(_ text: String) -> JSONResult {
        mapped(parseResult(text)) { render($0, pretty: false) }
    }

    private static func mapped(_ result: Result<JSONNode, JSONParseError>,
                               _ transform: (JSONNode) -> String) -> JSONResult {
        switch result {
        case .success(let node): return .success(transform(node))
        case .failure(let error): return .failure(error)
        }
    }

    /// 把任意文本转成一个 JSON 字符串字面量（含首尾引号）。
    public static func escape(_ text: String) -> JSONResult {
        guard !text.isEmpty else {
            return .failure(.init(kind: .empty, line: 1, column: 1))
        }
        return .success(stringLiteral(text))
    }

    /// 去转义：整段是 JSON 字符串字面量就按 JSON 解；否则按常见转义序列松散还原。
    public static func unescape(_ text: String) -> JSONResult {
        guard !text.isEmpty else {
            return .failure(.init(kind: .empty, line: 1, column: 1))
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count >= 2, trimmed.hasPrefix("\""), trimmed.hasSuffix("\""),
           case .success(.string(let value)) = parseResult(trimmed) {
            return .success(value.decoded)
        }
        return .success(looseUnescape(text))
    }

    public static func toTypeScript(_ text: String) -> JSONResult {
        switch parseResult(text) {
        case .failure(let error):
            return .failure(error)
        case .success(let node):
            return .success(TypeScriptRenderer.render(node))
        }
    }

    // MARK: - 解析

    private static func parseResult(_ text: String) -> Result<JSONNode, JSONParseError> {
        do {
            var parser = JSONParser(text)
            return .success(try parser.parseDocument())
        } catch let error as JSONParseError {
            return .failure(error)
        } catch {
            return .failure(.init(kind: .unexpectedToken(String(describing: error)), line: 1, column: 1))
        }
    }

    // MARK: - 输出

    private static func render(_ node: JSONNode, pretty: Bool) -> String {
        pretty ? prettyText(node, indent: 0) : compact(node)
    }

    private static func compact(_ node: JSONNode) -> String {
        switch node {
        case .object(let members):
            return "{" + members.map { "\($0.key.raw):\(compact($0.value))" }.joined(separator: ",") + "}"
        case .array(let items):
            return "[" + items.map(compact).joined(separator: ",") + "]"
        case .string(let value): return value.raw
        case .number(let raw): return raw
        case .bool(let value): return value ? "true" : "false"
        case .null: return "null"
        }
    }

    private static func prettyText(_ node: JSONNode, indent: Int) -> String {
        let pad = String(repeating: "  ", count: indent)
        let childPad = String(repeating: "  ", count: indent + 1)
        switch node {
        case .object(let members):
            guard !members.isEmpty else { return "{}" }
            let body = members.map { member in
                "\(childPad)\(member.key.raw): \(prettyText(member.value, indent: indent + 1))"
            }.joined(separator: ",\n")
            return "{\n\(body)\n\(pad)}"
        case .array(let items):
            guard !items.isEmpty else { return "[]" }
            let body = items.map { "\(childPad)\(prettyText($0, indent: indent + 1))" }
                .joined(separator: ",\n")
            return "[\n\(body)\n\(pad)]"
        case .string(let value): return value.raw
        case .number(let raw): return raw
        case .bool(let value): return value ? "true" : "false"
        case .null: return "null"
        }
    }

    private static func stringLiteral(_ text: String) -> String {
        var out = "\""
        for ch in text {
            switch ch {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{08}": out += "\\b"
            case "\u{0C}": out += "\\f"
            default:
                if let scalar = ch.unicodeScalars.first, scalar.value < 0x20 {
                    out += String(format: "\\u%04x", scalar.value)
                } else {
                    out.append(ch)
                }
            }
        }
        out += "\""
        return out
    }

    private static func looseUnescape(_ text: String) -> String {
        let chars = Array(text)
        var out = ""
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            guard ch == "\\", i + 1 < chars.count else {
                out.append(ch)
                i += 1
                continue
            }
            let next = chars[i + 1]
            switch next {
            case "n": out.append("\n"); i += 2
            case "r": out.append("\r"); i += 2
            case "t": out.append("\t"); i += 2
            case "b": out.append("\u{08}"); i += 2
            case "f": out.append("\u{0C}"); i += 2
            case "\"": out.append("\""); i += 2
            case "\\": out.append("\\"); i += 2
            case "/": out.append("/"); i += 2
            case "u":
                if let decoded = decodeUnicodeEscape(chars, at: i) {
                    out.append(decoded.character)
                    i = decoded.nextIndex
                } else {
                    out.append("\\")
                    i += 1
                }
            default:
                out.append(ch)
                out.append(next)
                i += 2
            }
        }
        return out
    }

    /// 处理 `\uXXXX`，含代理对；返回字符与下一个未消费下标。
    private static func decodeUnicodeEscape(_ chars: [Character], at index: Int) -> (character: Character, nextIndex: Int)? {
        guard index + 5 < chars.count, chars[index] == "\\", chars[index + 1] == "u" else { return nil }
        guard let high = hex4(chars, from: index + 2) else { return nil }
        if (0xD800...0xDBFF).contains(high) {
            guard index + 11 < chars.count,
                  chars[index + 6] == "\\", chars[index + 7] == "u",
                  let low = hex4(chars, from: index + 8),
                  (0xDC00...0xDFFF).contains(low) else { return nil }
            let combined = 0x10000 + ((high - 0xD800) << 10) + (low - 0xDC00)
            guard let scalar = Unicode.Scalar(combined) else { return nil }
            return (Character(scalar), index + 12)
        }
        guard let scalar = Unicode.Scalar(high) else { return nil }
        return (Character(scalar), index + 6)
    }

    private static func hex4(_ chars: [Character], from index: Int) -> UInt32? {
        guard index + 3 < chars.count else { return nil }
        var value: UInt32 = 0
        for offset in 0..<4 {
            guard let digit = hexValue(chars[index + offset]) else { return nil }
            value = value * 16 + digit
        }
        return value
    }

    private static func hexValue(_ ch: Character) -> UInt32? {
        guard let ascii = ch.asciiValue else { return nil }
        switch ascii {
        case 48...57: return UInt32(ascii - 48)
        case 65...70: return UInt32(ascii - 55)
        case 97...102: return UInt32(ascii - 87)
        default: return nil
        }
    }
}

// MARK: - AST

private struct JSONMember: Equatable {
    let key: JSONString
    let value: JSONNode
}

private struct JSONString: Equatable {
    /// 原始字面量：含首尾引号与原始转义，格式化/压缩时原样吐回。
    let raw: String
    /// 解码后的内容，TypeScript 的键名/属性名用它。
    let decoded: String
}

private indirect enum JSONNode: Equatable {
    case object([JSONMember])
    case array([JSONNode])
    case string(JSONString)
    case number(String)
    case bool(Bool)
    case null
}

// MARK: - 递归下降解析器

private struct JSONParser {
    private let chars: [Character]
    private var index = 0
    private var line = 1
    private var column = 1
    private var depth = 0
    private static let maxDepth = 256

    init(_ text: String) {
        chars = Array(text)
    }

    mutating func parseDocument() throws -> JSONNode {
        skipWhitespace()
        guard !isAtEnd else { throw error(.empty) }
        let value = try parseValue()
        skipWhitespace()
        guard isAtEnd else { throw error(.trailingContent) }
        return value
    }

    private var isAtEnd: Bool { index >= chars.count }

    private func peek(_ offset: Int = 0) -> Character? {
        let target = index + offset
        return target < chars.count ? chars[target] : nil
    }

    @discardableResult
    private mutating func advance() -> Character {
        let ch = chars[index]
        index += 1
        if ch == "\n" {
            line += 1
            column = 1
        } else {
            column += 1
        }
        return ch
    }

    private mutating func skipWhitespace() {
        while let ch = peek(), ch == " " || ch == "\t" || ch == "\n" || ch == "\r" {
            _ = advance()
        }
    }

    private func error(_ kind: JSONParseError.Kind) -> JSONParseError {
        JSONParseError(kind: kind, line: line, column: column)
    }

    private static func isDigit(_ ch: Character) -> Bool {
        ch >= "0" && ch <= "9"
    }

    private mutating func parseValue() throws -> JSONNode {
        skipWhitespace()
        guard let ch = peek() else { throw error(.unexpectedToken("EOF")) }
        switch ch {
        case "{": return try parseObject()
        case "[": return try parseArray()
        case "\"": return .string(try parseString())
        case "t": try expectLiteral("true"); return .bool(true)
        case "f": try expectLiteral("false"); return .bool(false)
        case "n": try expectLiteral("null"); return .null
        case "-": return .number(try parseNumber())
        default:
            if Self.isDigit(ch) { return .number(try parseNumber()) }
            throw error(.unexpectedCharacter(String(ch)))
        }
    }

    private mutating func expectLiteral(_ literal: String) throws {
        for expected in literal {
            guard let ch = peek() else { throw error(.unexpectedToken(literal)) }
            guard ch == expected else { throw error(.unexpectedCharacter(String(ch))) }
            _ = advance()
        }
    }

    private mutating func parseObject() throws -> JSONNode {
        guard depth < Self.maxDepth else { throw error(.tooDeep) }
        depth += 1
        defer { depth -= 1 }
        _ = advance() // {
        skipWhitespace()
        var members: [JSONMember] = []
        if peek() == "}" {
            _ = advance()
            return .object(members)
        }
        while true {
            skipWhitespace()
            guard let ch = peek() else { throw error(.unterminatedString) }
            guard ch == "\"" else { throw error(.unexpectedCharacter(String(ch))) }
            let key = try parseString()
            skipWhitespace()
            guard peek() == ":" else {
                let token = peek().map(String.init) ?? "EOF"
                throw error(.unexpectedToken(token))
            }
            _ = advance()
            let value = try parseValue()
            members.append(JSONMember(key: key, value: value))
            skipWhitespace()
            if peek() == "," {
                _ = advance()
                continue
            }
            if peek() == "}" {
                _ = advance()
                break
            }
            let token = peek().map(String.init) ?? "EOF"
            throw error(.unexpectedToken(token))
        }
        return .object(members)
    }

    private mutating func parseArray() throws -> JSONNode {
        guard depth < Self.maxDepth else { throw error(.tooDeep) }
        depth += 1
        defer { depth -= 1 }
        _ = advance() // [
        skipWhitespace()
        var items: [JSONNode] = []
        if peek() == "]" {
            _ = advance()
            return .array(items)
        }
        while true {
            let value = try parseValue()
            items.append(value)
            skipWhitespace()
            if peek() == "," {
                _ = advance()
                continue
            }
            if peek() == "]" {
                _ = advance()
                break
            }
            let token = peek().map(String.init) ?? "EOF"
            throw error(.unexpectedToken(token))
        }
        return .array(items)
    }

    private mutating func parseString() throws -> JSONString {
        _ = advance() // opening quote
        var raw = "\""
        var decoded = ""
        while true {
            guard let ch = peek() else { throw error(.unterminatedString) }
            if ch == "\"" {
                _ = advance()
                raw.append("\"")
                return JSONString(raw: raw, decoded: decoded)
            }
            if ch == "\\" {
                raw.append(advance())
                guard let esc = peek() else { throw error(.unterminatedString) }
                raw.append(advance())
                switch esc {
                case "\"": decoded.append("\"")
                case "\\": decoded.append("\\")
                case "/": decoded.append("/")
                case "b": decoded.append("\u{08}")
                case "f": decoded.append("\u{0C}")
                case "n": decoded.append("\n")
                case "r": decoded.append("\r")
                case "t": decoded.append("\t")
                case "u":
                    let high = try consumeHex4(into: &raw)
                    if (0xD800...0xDBFF).contains(high) {
                        guard peek() == "\\", peek(1) == "u" else { throw error(.invalidEscape) }
                        raw.append(advance())
                        raw.append(advance())
                        let low = try consumeHex4(into: &raw)
                        guard (0xDC00...0xDFFF).contains(low) else { throw error(.invalidEscape) }
                        let combined = 0x10000 + ((high - 0xD800) << 10) + (low - 0xDC00)
                        guard let scalar = Unicode.Scalar(combined) else { throw error(.invalidEscape) }
                        decoded.append(Character(scalar))
                    } else if let scalar = Unicode.Scalar(high) {
                        decoded.append(Character(scalar))
                    } else {
                        throw error(.invalidEscape)
                    }
                default:
                    throw error(.invalidEscape)
                }
                continue
            }
            if let scalar = ch.unicodeScalars.first, scalar.value < 0x20 {
                throw error(.invalidEscape)
            }
            raw.append(advance())
            decoded.append(ch)
        }
    }

    private mutating func consumeHex4(into raw: inout String) throws -> UInt32 {
        var value: UInt32 = 0
        for _ in 0..<4 {
            guard let ch = peek() else { throw error(.unterminatedString) }
            guard let ascii = ch.asciiValue else { throw error(.invalidEscape) }
            let digit: UInt32
            switch ascii {
            case 48...57: digit = UInt32(ascii - 48)
            case 65...70: digit = UInt32(ascii - 55)
            case 97...102: digit = UInt32(ascii - 87)
            default: throw error(.invalidEscape)
            }
            raw.append(advance())
            value = value * 16 + digit
        }
        return value
    }

    private mutating func parseNumber() throws -> String {
        let start = index
        if peek() == "-" { _ = advance() }
        guard let first = peek(), Self.isDigit(first) else { throw error(.invalidNumber) }
        if first == "0" {
            _ = advance()
            if let next = peek(), Self.isDigit(next) { throw error(.invalidNumber) }
        } else {
            while let ch = peek(), Self.isDigit(ch) { _ = advance() }
        }
        if peek() == "." {
            _ = advance()
            guard let ch = peek(), Self.isDigit(ch) else { throw error(.invalidNumber) }
            while let ch = peek(), Self.isDigit(ch) { _ = advance() }
        }
        if let e = peek(), e == "e" || e == "E" {
            _ = advance()
            if let sign = peek(), sign == "+" || sign == "-" { _ = advance() }
            guard let ch = peek(), Self.isDigit(ch) else { throw error(.invalidNumber) }
            while let ch = peek(), Self.isDigit(ch) { _ = advance() }
        }
        return String(chars[start..<index])
    }
}

// MARK: - TypeScript 渲染

private final class TypeScriptRenderer {
    private var declarations: [String] = []
    private var usedNames: Set<String> = []
    private var arrayInterfaces: [String: String] = [:]
    private var rootName = "Root"

    static func render(_ node: JSONNode) -> String {
        let renderer = TypeScriptRenderer()
        let body: String
        switch node {
        case .object(let members) where !members.isEmpty:
            let name = renderer.declareInterface(members, hint: "Root", dedupeBySignature: false)
            renderer.rootName = name
            body = ""
        case .array(let items):
            body = "export type Root = \(renderer.arrayType(items, hint: "RootItem"));\n"
        default:
            body = "export type Root = \(renderer.typeExpr(node, hint: "Root"));\n"
        }
        let ordered = renderer.declarations.filter { $0.hasPrefix("export interface \(renderer.rootName) ") }
            + renderer.declarations.filter { !$0.hasPrefix("export interface \(renderer.rootName) ") }
        let decls = ordered.isEmpty ? "" : ordered.joined(separator: "\n\n") + "\n"
        return body + decls
    }

    private func uniqueName(_ base: String) -> String {
        var candidate = base
        var suffix = 2
        while usedNames.contains(candidate) {
            candidate = base + String(suffix)
            suffix += 1
        }
        usedNames.insert(candidate)
        return candidate
    }

    private func typeName(from key: String) -> String {
        let pieces = key.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        var name = pieces.map { piece -> String in
            guard let first = piece.first else { return "" }
            return String(first).uppercased() + piece.dropFirst()
        }.joined()
        name = name.filter { ch in
            guard let ascii = ch.asciiValue else { return false }
            return (ascii >= 48 && ascii <= 57) || (ascii >= 65 && ascii <= 90) || (ascii >= 97 && ascii <= 122)
        }
        if name.isEmpty || (name.first.map { $0 >= "0" && $0 <= "9" } ?? true) {
            return "Item"
        }
        return name
    }

    private func singular(_ name: String) -> String {
        if name.count > 1, name.hasSuffix("s"), !name.hasSuffix("ss") {
            return String(name.dropLast())
        }
        return name
    }

    private func typeExpr(_ node: JSONNode, hint: String) -> String {
        switch node {
        case .object(let members):
            guard !members.isEmpty else { return "Record<string, unknown>" }
            return declareInterface(members, hint: hint, dedupeBySignature: true)
        case .array(let items):
            return arrayType(items, hint: hint)
        case .string: return "string"
        case .number: return "number"
        case .bool: return "boolean"
        case .null: return "null"
        }
    }

    private func arrayType(_ items: [JSONNode], hint: String) -> String {
        guard !items.isEmpty else { return "unknown[]" }
        let elementHint = singular(typeName(from: hint))
        var types: [String] = []
        for item in items {
            let type = typeExpr(item, hint: elementHint)
            if !types.contains(type) { types.append(type) }
        }
        let joined = types.joined(separator: " | ")
        let needsParens = types.count > 1
        return needsParens ? "(\(joined))[]" : "\(joined)[]"
    }

    private func signature(_ node: JSONNode) -> String {
        switch node {
        case .object(let members):
            return "o{" + members.map { "\($0.key.decoded):\(signature($0.value))" }.joined(separator: ",") + "}"
        case .array(let items):
            return "[" + items.map(signature).joined(separator: ",") + "]"
        case .string: return "s"
        case .number: return "n"
        case .bool: return "b"
        case .null: return "null"
        }
    }

    private func declareInterface(_ members: [JSONMember], hint: String, dedupeBySignature: Bool) -> String {
        if dedupeBySignature {
            let key = signature(.object(members))
            if let existing = arrayInterfaces[key] { return existing }
            let name = uniqueName(typeName(from: hint))
            arrayInterfaces[key] = name
            return buildInterface(members, name: name)
        }
        let name = uniqueName(typeName(from: hint))
        return buildInterface(members, name: name)
    }

    private func buildInterface(_ members: [JSONMember], name: String) -> String {
        var seen = Set<String>()
        var lines: [String] = []
        for member in members {
            let key = member.key.decoded
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            let property = propertyName(key)
            let hint = typeName(from: key)
            let type = typeExpr(member.value, hint: hint)
            lines.append("  \(property): \(type);")
        }
        let body = lines.joined(separator: "\n")
        let declaration = "export interface \(name) {\n\(body)\n}"
        declarations.append(declaration)
        return name
    }

    private func propertyName(_ key: String) -> String {
        if isIdentifier(key) { return key }
        return JSONToolkit.escape(key).output ?? "\"\(key)\""
    }

    private func isIdentifier(_ text: String) -> Bool {
        guard let first = text.unicodeScalars.first else { return false }
        func isHead(_ scalar: Unicode.Scalar) -> Bool {
            let v = scalar.value
            return (v >= 65 && v <= 90) || (v >= 97 && v <= 122) || v == 95 || v == 36
        }
        func isBody(_ scalar: Unicode.Scalar) -> Bool {
            isHead(scalar) || (scalar.value >= 48 && scalar.value <= 57)
        }
        guard isHead(first) else { return false }
        return text.unicodeScalars.dropFirst().allSatisfy(isBody)
    }
}
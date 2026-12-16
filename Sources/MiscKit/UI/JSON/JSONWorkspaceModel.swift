import Foundation
import MiscKitCore
import Observation

/// JSON 工作区的状态：输入、模式、结果在每次变化时同步重算（JSON 文本通常很小）。
@MainActor
@Observable
final class JSONWorkspaceModel {
    var input: String = ""
    private(set) var mode: JSONToolkit.Mode = .format
    private(set) var result: JSONResult = .failure(JSONParseError(kind: .empty, line: 1, column: 1))

    var isEmptyInput: Bool {
        input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var output: String? { result.output }

    var canCopy: Bool { output != nil }

    func load(seed: String) {
        let trimmed = seed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        input = seed
        recompute()
    }

    func setInput(_ text: String) {
        guard text != input else { return }
        input = text
        recompute()
    }

    func setMode(_ next: JSONToolkit.Mode) {
        guard next != mode else { return }
        mode = next
        recompute()
    }

    func reset() {
        input = ""
        mode = .format
        recompute()
    }

    @discardableResult
    func copyResult() -> Bool {
        guard let output else { return false }
        ClipboardGuard.shared.write(output)
        return true
    }

    private func recompute() {
        if isEmptyInput {
            result = .failure(JSONParseError(kind: .empty, line: 1, column: 1))
        } else {
            result = JSONToolkit.transform(input, mode: mode)
        }
    }
}
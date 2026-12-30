import Foundation
import Testing
@testable import MiscKitCore

@Suite("Hosts 段独占选择")
@MainActor
struct HostsExclusiveSelectionTests {
    private struct Fixture {
        let store: HostsStore
        let cleanup: () -> Void
    }

    private func makeFixture(_ text: String) throws -> Fixture {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("misckit-hotkey-hosts-\(UUID().uuidString)", isDirectory: true)
        let hosts = root.appendingPathComponent("hosts")
        let support = root.appendingPathComponent("Support", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try text.write(to: hosts, atomically: true, encoding: .utf8)
        let store = HostsStore(paths: HostsPaths(hostsFile: hosts, supportDirectory: support))
        store.ensureLoaded()
        return Fixture(store: store, cleanup: { try? FileManager.default.removeItem(at: root) })
    }

    /// 段标题必须是 `#-------- 名称 --------`，第一个段自动是基座。
    private static let threeSections = """
    # 合成 fixture，仅用于测试
    #-------- 共用 --------
    127.0.0.1 localhost

    #-------- dev --------
    10.0.0.1 example.test

    #-------- staging --------
    10.0.0.2 example.test
    """

    @Test("选一个叠加段：基座留着，另一个叠加段关掉")
    func selectsOneOverlay() throws {
        let fixture = try makeFixture(Self.threeSections)
        defer { fixture.cleanup() }
        let store = fixture.store
        let dev = try #require(store.sections.first { $0.name == "dev" })
        let staging = try #require(store.sections.first { $0.name == "staging" })
        store.setSectionEnabled(staging.id, enabled: true)

        #expect(store.selectSectionExclusive(dev.id) == true)
        #expect(store.sections.first { $0.id == dev.id }?.isEnabled == true)
        #expect(store.sections.first { $0.id == staging.id }?.isEnabled == false)
        #expect(store.sections.contains { $0.isBase && !$0.isEnabled } == false)
    }

    @Test("本来就是这个状态、或段不存在时返回 false，不白写一次")
    func repeatedSelectionIsNoop() throws {
        let fixture = try makeFixture(Self.threeSections)
        defer { fixture.cleanup() }
        let dev = try #require(fixture.store.sections.first { $0.name == "dev" })

        #expect(fixture.store.selectSectionExclusive(dev.id) == true)
        #expect(fixture.store.selectSectionExclusive(dev.id) == false)
        #expect(fixture.store.selectSectionExclusive(UUID()) == false)
    }
}

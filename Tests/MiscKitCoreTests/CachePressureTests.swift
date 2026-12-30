import Foundation
import Testing
@testable import MiscKitCore

@Suite("缓存压力回收")
struct CachePressureTests {
    @Test("注册的缓存清理在 tighten 时执行，注销后不再执行")
    @MainActor
    func tightenClearsRegisteredCaches() {
        let center = CachePressureCenter.shared
        var cleared = 0
        let token = center.register { cleared += 1 }
        center.tighten()
        #expect(cleared == 1)
        center.unregister(token)
        center.tighten()
        #expect(cleared == 1)
    }
}
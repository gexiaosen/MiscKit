import Foundation
import Testing

@testable import MiscKitCore

/// 模块边界门禁（棘轮）。
///
/// 架构方向：主框架（Kernel）+ 每个功能自带存储、通过注入拿能力。存量代码还没迁完，
/// 所以这里不要求"现在就是干净的"，而是把 2026-12-30 的现状钉成基线：
/// **只许往下调，不许再往上长**。新增违规会让 `make test` 直接失败，
/// 对应迁移阶段（见 docs/architecture-isolation-and-memory.md）修掉后顺手调低基线。
@Suite("模块边界门禁")
struct ArchitectureGuardTests {
    private func repoRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private func sourcesRoot() -> URL {
        repoRoot().appendingPathComponent("Sources")
    }

    private func swiftFiles() -> [URL] {
        let fm = FileManager.default
        guard let e = fm.enumerator(at: sourcesRoot(), includingPropertiesForKeys: nil) else { return [] }
        return (e.compactMap { $0 as? URL }).filter { $0.pathExtension == "swift" }
    }

    private func relativePath(_ url: URL) -> String {
        let root = repoRoot().standardizedFileURL.path
        let path = url.standardizedFileURL.path
        return path.hasPrefix(root + "/") ? String(path.dropFirst(root.count + 1)) : path
    }

    /// 去掉整行注释，避免文档注释里提到别的 Store 也被当成引用。
    private func strippedCode(_ text: String) -> String {
        text.split(separator: "\n", omittingEmptySubsequences: false).filter {
            !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//")
        }.joined(separator: "\n")
    }

    // MARK: - 1. 功能目录不得引用其它功能

    /// 每个功能拥有的目录与对外名字（Store / Runtime 类型）。内核（Settings / Registry / Tools /
    /// Actions / Hotkey / UserContent）不在这张表里——内核负责编排，允许引用各功能。
    private let featureOwners: [(id: String, dirs: [String], symbols: [String])] = [
        ("otp", ["MiscKitCore/OTP", "MiscKit/UI/OTP"], ["OTPStore", "OTPBackupManager"]),
        ("githubStars", ["MiscKitCore/GitHubStars", "MiscKit/UI/GitHubStars"], ["GitHubStarsStore"]),
        ("hosts", ["MiscKitCore/Hosts", "MiscKit/UI/Hosts"], ["HostsStore"]),
        ("calc", ["MiscKitCore/Calc", "MiscKit/UI/Calc"], ["CalcStore"]),
        ("color", ["MiscKitCore/Color", "MiscKit/UI/Color"], ["ColorStore"]),
        ("memo", ["MiscKitCore/Memos", "MiscKit/UI/Memo"], ["MemoStore"]),
        ("snippet", ["MiscKitCore/Snippets"], ["SnippetStore"]),
        ("quicklink", ["MiscKitCore/Quicklinks"], ["QuicklinkStore"]),
        ("networkMonitor", ["MiscKitCore/NetworkMonitor", "MiscKit/UI/NetworkMonitor"], ["NetworkMonitorRuntime"]),
        ("files", ["MiscKitCore/Files"], ["FileIndex", "FileSearchService", "FileSearchStores"]),
        ("reminders", ["MiscKitCore/Reminders"], ["ReminderLogStore"]),
        ("translation", ["MiscKitCore/Translation", "MiscKit/UI/Translation"], ["TranslationService"]),
    ]

    /// 存量例外：三处关键词冲突校验里的互查（Phase 3 把冲突校验收进内核 KeywordRegistry 后删掉）。
    private let crossReferenceAllowlist: Set<String> = [
        "Sources/MiscKitCore/Snippets/SnippetStore.swift:quicklink:QuicklinkStore",
        "Sources/MiscKitCore/Quicklinks/QuicklinkStore.swift:snippet:SnippetStore",
    ]

    @Test("功能目录不引用其它功能的 Store / Runtime")
    func noNewCrossFeatureReferences() throws {
        var violations: [String] = []
        for file in swiftFiles() {
            let rel = relativePath(file)
            guard let owner = featureOwners.first(where: { feature in
                feature.dirs.contains { rel.hasPrefix("Sources/\($0)/") }
            }) else { continue }
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            let code = strippedCode(text)
            for other in featureOwners where other.id != owner.id {
                for symbol in other.symbols {
                    let pattern = "\\b\(symbol)\\b"
                    if code.range(of: pattern, options: .regularExpression) != nil {
                        violations.append("\(rel):\(other.id):\(symbol)")
                    }
                }
            }
        }
        let new = Set(violations).subtracting(crossReferenceAllowlist)
        #expect(new.isEmpty, "功能目录新增了对别的功能类型的直接引用：\(new.sorted().joined(separator: " | "))。请走 FeatureContext / 内核编排")
    }

    // MARK: - 2. 标准设置域不许再扩张

    /// 直接读写 `UserDefaults.standard`（或默认参数 `.standard`）的存量基线。
    /// 新功能/新文件一律走自己的 FeatureSettings；迁移掉一个就删一行、调低数字。
    private let standardDefaultsBaseline: [String: Int] = [
        "Sources/MiscKitCore/Settings/AppSettings.swift": 3,
    ]

    @Test("UserDefaults.standard 使用量只减不增")
    func standardDefaultsRatchet() throws {
        let pattern = try NSRegularExpression(pattern: #"UserDefaults\.standard|UserDefaults = \.standard|defaults: \.standard"#)
        var offenders: [String] = []
        var total = 0
        for file in swiftFiles() {
            let rel = relativePath(file)
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            let range = NSRange(text.startIndex..., in: text)
            let count = pattern.numberOfMatches(in: text, range: range)
            guard count > 0 else { continue }
            total += count
            let allowed = standardDefaultsBaseline[rel] ?? 0
            if count > allowed {
                offenders.append("\(rel) 现 \(count) 处（基线 \(allowed)）")
            }
        }
        let ceiling = standardDefaultsBaseline.values.reduce(0, +)
        #expect(offenders.isEmpty, "标准设置域出现新增用法：\(offenders.joined(separator: " | "))。请用注入的 UserDefaults / 功能自己的存储")
        #expect(total <= ceiling, "标准设置域总量从 \(ceiling) 涨到 \(total)")
    }

    // MARK: - 3. static shared 单例只减不增

    /// `static let shared` 会让功能绕过 FeatureContext 直接拿全局对象，也会把对象钉在进程生命周期里。
    /// 基线是 2026-12-30 的 44 个文件 / 48 处；新增文件、单个文件多写一个都会失败。
    /// 内核全局服务（如 CachePressureCenter）若确需新增，必须在这里显式记账。
    private let sharedSingletonBaseline: [String: Int] = [
        "Sources/MiscKit/App/CopyHUDController.swift": 1,
        "Sources/MiscKit/App/ReminderCenter.swift": 1,
        "Sources/MiscKit/App/ReminderOverlayController.swift": 1,
        "Sources/MiscKit/App/UpdateCenter.swift": 2,
        "Sources/MiscKit/UI/LauncherView.swift": 1,
        "Sources/MiscKit/UI/NetworkMonitor/NetworkMonitorSupport.swift": 1,
        "Sources/MiscKit/UI/Settings/SettingsRootView.swift": 1,
        "Sources/MiscKit/UI/Translation/LocalModelRuntime.swift": 1,
        "Sources/MiscKit/UI/Translation/TranslationModelStore.swift": 1,
        "Sources/MiscKit/UI/Translation/TranslationService.swift": 1,
        "Sources/MiscKitCore/Actions/ClipboardGuard.swift": 1,
        "Sources/MiscKitCore/Actions/ClipboardWatch.swift": 1,
        "Sources/MiscKitCore/Apps/AppIndex.swift": 1,
        "Sources/MiscKitCore/Apps/SettingsPaneIndex.swift": 1,
        "Sources/MiscKitCore/Calc/CalcStore.swift": 1,
        "Sources/MiscKitCore/Color/ColorPalette.swift": 1,
        "Sources/MiscKitCore/Diagnostics/CachePressureCenter.swift": 1,
        "Sources/MiscKitCore/Color/ColorStore.swift": 1,
        "Sources/MiscKitCore/Feature/FeatureRegistry.swift": 1,
        "Sources/MiscKitCore/Files/FileSearchService.swift": 1,
        "Sources/MiscKitCore/Files/FileSearchStores.swift": 3,
        "Sources/MiscKitCore/Files/HiddenFileIndex.swift": 1,
        "Sources/MiscKitCore/Files/Index/FileIndex.swift": 1,
        "Sources/MiscKitCore/GitHubStars/GitHubAIKeyStore.swift": 1,
        "Sources/MiscKitCore/GitHubStars/GitHubStarsStore.swift": 1,
        "Sources/MiscKitCore/GitHubStars/GitHubTokenStore.swift": 1,
        "Sources/MiscKitCore/Hosts/HostsStore.swift": 1,
        "Sources/MiscKitCore/Hotkey/DoubleTapMonitor.swift": 1,
        "Sources/MiscKitCore/Hotkey/HotkeyCenter.swift": 1,
        "Sources/MiscKitCore/Hotkey/HotkeyDispatcher.swift": 1,
        "Sources/MiscKitCore/Memos/MemoStore.swift": 1,
        "Sources/MiscKitCore/NetworkMonitor/Engine/TrafficInterfaceCounters.swift": 1,
        "Sources/MiscKitCore/NetworkMonitor/NetworkMonitorPreferences.swift": 1,
        "Sources/MiscKitCore/NetworkMonitor/NetworkMonitorRuntime.swift": 1,
        "Sources/MiscKitCore/OTP/Backup/OTPBackupManager.swift": 1,
        "Sources/MiscKitCore/Translation/TranslationPreferences.swift": 1,
        "Sources/MiscKitCore/Reminders/ReminderPreferences.swift": 1,
        "Sources/MiscKitCore/OTP/OTPStore.swift": 1,
        "Sources/MiscKitCore/Permissions/PermissionCenter.swift": 1,
        "Sources/MiscKitCore/Quicklinks/QuicklinkStore.swift": 1,
        "Sources/MiscKitCore/Registry/ToolRegistry.swift": 2,
        "Sources/MiscKitCore/Reminders/ReminderPlan.swift": 1,
        "Sources/MiscKitCore/Settings/AppSettings.swift": 1,
        "Sources/MiscKitCore/Settings/FeatureKeywords.swift": 1,
        "Sources/MiscKitCore/Snippets/SnippetStore.swift": 1,
        "Sources/MiscKitCore/Theme/AccessibilityPreferences.swift": 1,
    ]

    @Test("static shared 单例只减不增")
    func sharedSingletonRatchet() throws {
        let pattern = try NSRegularExpression(pattern: #"static (?:let|var) shared\b"#)
        var offenders: [String] = []
        var total = 0
        for file in swiftFiles() {
            let rel = relativePath(file)
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            let range = NSRange(text.startIndex..., in: text)
            let count = pattern.numberOfMatches(in: text, range: range)
            guard count > 0 else { continue }
            total += count
            let allowed = sharedSingletonBaseline[rel] ?? 0
            if count > allowed {
                offenders.append("\(rel) 现 \(count) 处（基线 \(allowed)）")
            }
        }
        let ceiling = sharedSingletonBaseline.values.reduce(0, +)
        #expect(offenders.isEmpty, "新增了 static shared 单例：\(offenders.joined(separator: " | "))。请走 FeatureContext 注入")
        #expect(total <= ceiling, "static shared 总量从 \(ceiling) 涨到 \(total)")
    }
}
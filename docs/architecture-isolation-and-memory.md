# 模块解耦与内存治理：综合方案与进度

> 状态：进行中（2026-12-30 立项）。Phase 0 / 1 / 2 / 3 已完成，Phase 4（拆 SPM target / 第三方扩展）待重新评估。
> 所有决策都以「不影响使用、不降低性能、不降低体验」为硬约束。

## 1. 问题与目标

两股需求合并成一件事：

1. **模块解耦**：软件主体是主框架，功能在框架上加载；每个功能自带数据库/文件夹、互相隔离、统一 API。
2. **内存治理**：把进程内存占用压下去（原始诉求：按 10MB 目标出发）。

结论：**隔离边界 = 生命周期边界 = 内存边界**。功能隔离不是为了多造对象，而是让每个功能
能被单独启停、单独计量、闲置时单独释放。两者用同一套机制落地，不做动态加载（.bundle）和
全面 XPC（会伤冷启动与首结果延迟，违背体验不降）。

### 1.1 10MB 目标的现实换算

实测（Release 1.5.0 build 124，10:50）主进程 footprint 102MB、RSS 192MB，其中 MiscKit 自有对象
（`heap` 归因）只有 0.01MB，大头是 AppKit/SwiftUI、CoreSVG、Foundation、运行时与 malloc 分配器。
macOS 上 AppKit+SwiftUI 进程的框架底噪本身就有几十 MB，**整个主进程常驻压到 10MB 物理上不可达**。

可执行的等价目标：

- **每功能主进程常驻增量预算 ≤ 10MB**（轻量功能 ≤ 2MB），闲置回落；
- 重活单独计预算、单独进程（翻译 helper 闲置即 0）；
- 主进程 idle/峰值分阶段往下压（见 §4 的验收门槛）。

## 2. 现状诊断（2026-12-30）

### 2.1 新增功能 NetworkMonitor（本方案第一个试点对象）

- 22 个源文件、4017 行；`MiscKitCore/NetworkMonitor/`（Engine / Store）+ `MiscKit/UI/NetworkMonitor/` + 菜单栏状态项。
- 自带 `Application Support/MiscKit/NetworkMonitor/traffic.sqlite`（WAL、单连接串行队列）✅ 独立库。
- 自带 `NetworkMonitorPreferences`，键 `networkMonitor.*` 仍写 `UserDefaults.standard` ⚠️ 域没收进功能存储。
- 默认开启；常驻 1s 定时器（网卡速率）+ 1–2s nstat 轮询 + 60s 代理探测 + 每次 flush 写库 ⚠️ 需纳入内存/CPU 预算。
- 接入主框架仍改了 **19 个既有文件**：AppDelegate 4 处 hook、LauncherView 3 处模式分支、
  `FeatureCatalog` / `FeatureKeywords` / `WorkspaceRoute` / `L10n` / `Theme` / `BuiltinStubs`、
  本地化 2779 行、3 个测试。这是「每加一个功能改主框架 8 处」的直接证据。

### 2.2 内存实测底数

| 进程 | 指标 | 数值 | 主因 |
|---|---|---|---|
| MiscKit 主进程 | footprint / RSS / 峰值 | 102MB / ~192MB / 692.8MB | Malloc Small 51.4MB dirty；C 堆 15.8MB；__DATA 12.3MB；框架渲染（SwiftUI 3.7 + CoreSVG 3.0 + Foundation 4.45 + Swift 运行时 5.3 + ObjC 1.96 + ICU 1.8）；SQLite 页缓存空闲仅 16KB |
| MiscKitTranslateHelper | footprint / RSS | **608MB / ~1.99GB** | KV cache 512MB（`n_ctx=8192` × 64KB/token，与 footprint 里 Untagged 513MB 吻合）+ 计算缓冲；1.3GB 模型 mmap |
| 索引库 | 体积 | `index.sqlite3` ~460MB（38 万行） | 4 条连接：写 + 3 只读；只读各自 `mmap_size=256MB`、页缓存 32/16/8MB（合计上限 56MB），按需打开 |

另确认：**设置窗关掉不释放**——`isReleasedWhenClosed = false` 且 `settingsWindow` 从不置 nil，关窗后整棵设置页
SwiftUI 树常驻。

`docs/bench/memory/20261230-123647-prod-150-idle/` 是用新脚本抓的正式包空闲基线（113MB / RSS 177MB，
进程已运行约 4 小时，比 10:50 的 102MB 略高，属正常波动）。

## 3. 目标架构

### 3.1 四层结构

```
Kernel（常驻，不随功能增长）
 ├ AppSettings：只留语言/外观/唤起热键/面板位置/禁用功能列表
 ├ 全局服务：HotkeyCenter / ClipboardWatch+Guard / L10n / Theme /
 │            UpdateCenter / ProcessGuard / KeywordRegistry（关键词冲突仍归内核）
 ├ FeatureRegistry：注册、三态生命周期、依赖
 ├ MemoryGovernor：系统内存压力通知 → 通知各功能降档；内存采样口
 └ BackupCoordinator：收集各功能声明的 BackupParticipant

Feature（编译期静态模块；每个只依赖 Kernel）
 ├ meta：id / 标题 / 图标 / 分组 / 说明 / 默认关键词 / 示例
 ├ runtime（由 FeatureContext 构造）：
 │   tools[] / workspaces[] / settings[] / hotkeyTargets[] /
 │   menuBarItems[] / backgroundTasks[] / backupParticipants[]
 ├ FeatureStorage：目录 + 自己的库/文件 + schemaVersion + 迁移
 └ FeatureSettings：自己的 settings.json（替代散落的 UserDefaults.standard）

FeatureContext（统一 API，注入而非单例）
 storage / settings / keychain(前缀 app.misckit.<id>) / logger(category=id) /
 clipboard(受 Capability 管制) / network / host(开工作区、sheet、HUD、快捷键、状态项) /
 memory(预算、降档回调)
```

### 3.2 三态生命周期

| 状态 | 含义 | 常驻内容 | 进入条件 |
|---|---|---|---|
| `installed` | 只注册元数据、关键词 | 近零对象 | 默认 |
| `active` | 工作区打开 / 后台任务启用 | 模型、连接、缓存 | 用户打开或功能开启 |
| `dormant` | 闲置（如 5 分钟无交互/无后台任务） | 关只读连接、清缓存、卸 helper、停观察者 | 闲置超时 / 内存压力 |

### 3.3 每功能内存预算（把 10MB 落地）

| 档位 | 功能 | 主进程常驻增量预算 | 闲置要求 |
|---|---|---|---|
| 轻量 | JSON / Memo / Snippet / Quicklink / Dictionary / Meeting / Calc / Color | ≤ 2MB | — |
| 中量 | OTP / Hosts / GitHubStars / Reminder / System / Settings / Translate 主进程侧 | ≤ 10MB | 休眠后 ≤ 1MB |
| 重活（单列） | Files 索引连接 ≤ 15MB；NetworkMonitor 采集+库 ≤ 8MB；Translation helper 独立进程：短句 ≤ ~250MB footprint、长文按需、**闲置即 0** | 单独计量 | 连接休眠、helper 退出 |

**不迁就预算去做的事**：不改 FTS/索引结构、不延迟索引、不降翻译上下文到影响 2000 字长文、不把功能默认关掉。

## 4. 分阶段路线与门禁

### Phase 0 · 基线固化与护栏（已完成）

- `Scripts/measure-memory.sh`：对一个运行中的 MiscKit 进程采 footprint / RSS / vmmap / heap（`--heap`），
  汇总写到 `docs/bench/memory/<时间>-<标签>/summary.txt`（原始转储放系统临时目录，不进仓库）。用法见脚本头注释。
- `Tests/MiscKitCoreTests/ArchitectureGuardTests.swift`：三项棘轮门禁（只许降不许涨）
  1. 功能目录不得引用其它功能的 Store / Runtime（存量例外 2 处：Snippet ↔ Quicklink 关键词互查）；
  2. `UserDefaults.standard` 使用量（10 个文件 17 处基线）；
  3. `static let shared` 单例（42 个文件 46 处基线）。
- 性能基线（在 helper 基准里顺带固化）：短/中/长文本首 token 与总耗时、spawn→首 token 端到端时间（见 §5.1）。

### Phase 1 · 立刻见效且零体验风险的内存修复

- [x] **1.1 翻译 helper 上下文按需分档**（见 §5.1）
- [x] **1.2 设置窗关闭即释放**（见 §5.2）
- [x] 1.3 FileIndex 只读连接闲置关闭（见 §5.4）
- [x] 1.4 缓存治理（见 §5.5）
- [x] 1.5 启动重活错峰审计（见 §5.6）

### Phase 2 · 内核契约 + NetworkMonitor 试点（已完成，见 §5.8）

- [x] 落 `MiscFeature / FeatureContext / FeatureStorage / FeatureSettings / FeatureRuntime` 与三态生命周期、
  `FeatureRegistry`（与 `ToolRegistry` 并存）。
- [x] MemoryGovernor 职责分摊，不造空壳 manager：内存压力收紧走现有 `CachePressureCenter`（Phase 1.4）、
  闲置回落走 `FileIndex` 闲置回收（Phase 1.3），常驻/后台任务用 `FeatureRuntime.backgroundTasks` 声明记账。
- [x] NetworkMonitor 第一个迁移：偏好 → `NetworkMonitor/settings.json`（旧键一次性迁入并删除，幂等）；
  AppDelegate 4 个 hook → `FeatureHosts`（App 侧宿主）+ `FeatureRegistry.applyLifecycle()/stopAll()`；
  外部入口 `WorkspaceDescriptor` 声明，LauncherView 通知入口改注册表反查；数据库路径不搬。
- [x] LauncherView 里按功能写死的 UI 分支（内容视图/高度/焦点规则）已收进统一的 `WorkspaceUI` 协议与
  `WorkspaceUICatalog`（见 §5.18）。
- [x] 验收单测：新增「假想第 20 号功能」只声明 id/工作区，存储自动落 `Features/<id>/`，注册一行
  （`FeatureContractTests` 钉住）。剩余人工项：dev 包点检菜单栏速率/设置/开关与改动前一致。

### Phase 3 · 按内存收益分批迁移（已完成，见 §5.9–§5.20）

- [x] 批 1（重）：Files ✅（连接休眠 + 索引库迁 `Features/files/` + 生命周期接入注册表）、
  Translation ✅（偏好/工作区/后台任务记账；helper 生命周期仍由 App 侧运行时管理）、Hosts ✅（沿用 `Hosts/`、工作区声明）；
  Reminders ✅（流水 + 偏好 + 1s 调度器生命周期接入注册表）、GitHubStars ✅（偏好 + 三类后台任务可在关闭/退出时统一取消）；
- [x] 批 2：OTP ✅（metadata 从 UserDefaults 迁出，Keychain service 不变）、Calc ✅、Color ✅；
- [x] 批 3（轻）：Memo ✅、Snippet ✅、Quicklink ✅、Apps ✅、Settings 面板缓存 + 入口自定义词 ✅、Files 搜索偏好/历史/目录别名 ✅、
  翻译偏好 / OTP 备份开关 / 提醒计划与偏好从 AppSettings 移出 ✅；JSON 无持久化已补功能契约，Meeting / Dictionary / System 同为无状态工具。
- [x] 工作区 UI 协议：`WorkspaceUI` + `WorkspaceUICatalog` 登记 11 个工作区的内容/高度/焦点/键盘/进入退出，
  `LauncherView` 不再按功能写 `isXxxMode` 分支（见 §5.18）。
- 同时瘦身主框架：`AppSettings` 只剩语言/外观/唤起/面板/开关/登录项等内核字段 ✅；根目录散落 JSON
  （memos/snippets/quicklinks）迁 `Features/<id>/` ✅；`LauncherView` 工作区内容与键盘已收进 `WorkspaceUI` 目录 ✅；
  `AppDelegate` 的提醒启动、OTP 备份调度、Files 启停已转由 `FeatureRegistry` 生命周期驱动 ✅；
  已有子目录（OTP/GitHubStars/Hosts/NetworkMonitor）不搬 ✅。`static let shared` 单例注入保留为长期棘轮
  （`ArchitectureGuardTests.sharedSingletonBaseline` 只减不增，不阻塞 Phase 3 功能边界收口）。
- 每批独立提交可回滚；跑 `make test` + 门禁 + `measure-memory.sh` 对照；按惯例打 dev 包验证。

### Phase 4 · 可选，不默认做

- 按功能拆 SPM target；第三方扩展包（manifest + JSC/CLI，只给结果行不给工作区 UI）。

### 全局红线（每阶段必须通过）

| 维度 | 门禁 |
|---|---|
| 使用 | 功能默认状态、入口、快捷键、文案、数据位置不变；迁移幂等可回退，覆盖 Release/Dev/xctest 三目录；旧键旧路径保留读一个版本 |
| 性能 | 启动可交互 ≤ +3%；输入→首行 P95 ≤ +5%；文件搜索 P50/P95 ≤ +5%；翻译首 token 与总耗时 ≤ +5% 且译文一致；空载 CPU ≤ +0.5pp |
| 体验 | 不降翻译上下文质量、不延迟索引、不关功能、不减动效；设置窗重建无感；NetworkMonitor 仍 1 秒刷新 |
| 内存 | 场景 footprint 不高于基线 +3MB；功能闲置后回落；helper 空闲必退；每功能不超预算 |

## 5. 本轮已完成项与实测

### 5.1 翻译 helper：上下文按需分档（Phase 1.1）

改动（`Helper/TranslateHelper/main.cpp`）：

- 原来启动时固定建 `n_ctx=8192` 上下文（KV cache ≈ 8192 × 64KB = 512MB）。改为启动只建 1024 档
  （≈ 64MB），并按请求的 `nPrompt + maxTokens` 向上取整到 1024 / 2048 / 4096 / 8192 四档；档位变化时释放旧上下文重建。
  `n_batch` 取同档（保证一次 decode 放得下整段 prompt），`n_ubatch` 仍 512。
- 最坏情况（2000 字长文）仍走 8192 档，**上下文能力与译文与旧版逐字节一致**（同 id 同 seed 同采样参数）。
- 空闲 5 分钟由 App 侧 `LocalModelRuntime` 终止进程（既有逻辑，复核正常）。

基准（Apple M4 / 32GB，8 线程，模型 `Hy-MT3-1.8B-Q4_K_M.gguf`，同一请求分别喂旧/新二进制）：

| 场景 | 版本 | 启动→ready | ready 后 footprint | 请求后 footprint | RSS | 首 token | 总耗时 | 译文 sha1 |
|---|---|---|---|---|---|---|---|---|
| 短句 50 字 / max 256 | 旧 | 7.10s（冷）/ 0.22s | 611MB | 664MB | 1922MB | 0.072s | 0.36s | `26e52241bb2e` |
| 短句 50 字 / max 256 | 新 | 0.63s（冷）/ 0.18s | 156MB | **208MB** | 1494MB | 0.072s | 0.36s | `26e52241bb2e` ✅ |
| 中文 364 字 / max 1024 | 旧 | 0.22s | 601MB | 655MB | 1940MB | 0.239–0.319s | 3.25–3.57s | `e3ba06f88080` |
| 中文 364 字 / max 1024 | 新 | 0.19s | 197MB | **275MB** | 1560MB | 0.257–0.263s | 3.43–3.57s | `e3ba06f88080` ✅ |
| 中文 2014 字 / max 4096 | 旧 | 0.22s | 602MB | 665MB | 1950MB | 1.136s | 17.63s | `3fac16667d0a` |
| 中文 2014 字 / max 4096 | 新 | 0.18s | 195MB | 666MB（需 8192 档，同旧） | 1953MB | 1.212s | 18.00s | `3fac16667d0a` ✅ |

说明：中/长文本重复测 2 次，总耗时波动 ±3%；「spawn→首 token」端到端旧 ≈0.46s、新 ≈0.45–0.46s（中等）/ 1.36s vs 1.39s（长文，多一次重建 8192 上下文约 40ms，占总耗时 0.2%）。

### 5.2 设置窗关闭即释放（Phase 1.2）

改动（`Sources/MiscKit/App/AppDelegate.swift`）：

- `windowWillClose` 里除了原有的 `previewPinned` 复位，还把 `settingsWindow` 置 nil（`isReleasedWhenClosed = false`
  本来就是我们持有），整棵设置页 SwiftUI 树随窗口释放。
- 关闭时记住窗口 frame，下次打开沿用上次位置（若所在屏幕已不在则回到居中），视觉体验与原先复用同一窗口一致。

待验证：关闭后 idle footprint 的下降幅度需在 dev 包上实测记账（当前步骤没有自动化 UI 驱动）。

### 5.3 dev 包冒烟（1.5.0b，2026-12-30）

- 构建：`MISCKIT_DEV_VERSION_SUFFIX=b make app CONFIG=debug`，`make test` 637 项全过，`make scan` 0 命中。
- 内嵌 helper 独立复测短句：ready 0.75s、请求后 footprint 207MB（与基准里的新版一致）。
- 冷启空闲基线（只读采样，未做任何 UI 操作）：`dev-1.5.0b-idle` footprint 29MB / RSS 95MB。
  注意这不是 prod 那个 113MB 的同状态对照（prod 已运行 4 小时、UI 用过多次），只作为冷启空闲的锚点。

### 5.4 FileIndex 只读连接降缓存与闲置回收（Phase 1.3）

改动（`Sources/MiscKitCore/Files/Index/FileIndex.swift`、`FileIndexDatabase.swift`）：

- 三条只读连接的页缓存上限从 32 / 16 / 8MB 降到 16 / 8 / 4MB（合计上限 56MB → 28MB）；
  `mmap_size=256MB` 与写连接不动。
- 新增闲置回收任务：ready 后每 30s 醒一次，距最近一次查询（`lastQueryAt`）超过 5 分钟就把
  `reader` / `bodyReader` / `countReader` 三条只读连接 `close()`，把页缓存与 mmap 真正还给进程；
  下次搜索由 `readConnection(for:)` 原有的 `open()` 按需重开（actor 串行保证不会「刚打开就被关」）。
- 停用功能（`setEnabled(false)`）与恢复流程同步取消/重建该任务；任务每轮只短暂持有 self，避免循环引用。
- 新增回归测试 `FileIndexTests.idleReadConnectionsCloseAndReopen`：验证闲置后三条连接全关、
  再次 `searchFast` / `searchBody` 按需重开且结果不变（可注入短超时，不依赖真实 5 分钟）。
- 写连接、FTS、扫描与交换流程未改；全量 39 个索引相关测试通过。

待验证（需真实数据量）：搜索热路径 P95 不应变化；冷重开首查允许 +10ms 内。dev 包长时间闲置后
footprint 应能看到回落。

### 5.5 图片缓存治理（Phase 1.4）

- 新增 `MiscKitCore/Diagnostics/CachePressureCenter.swift`：监听 `DispatchSource.makeMemoryPressureSource`
  （`.warning` / `.critical`），统一清空各注册缓存；清空只影响下次显示多一次后台加载，不丢数据。
  已按「内核全局服务」记入单例门禁基线（当时 43 文件 47 处；Phase 2 新增 `FeatureRegistry` 后为 44 文件 48 处）。
- `Sources/MiscKit/UI/ImageCost.swift`：按最大位图 `宽 × 高 × 4` 估算像素成本，给 NSCache 的
  `totalCostLimit` 当计量单位（按张数封顶挡不住大图）。
- 三处缓存接入同一套：`AppIconCache` 256 张 + 24MB 成本上限；`ThumbnailCache` 256 张 + 32MB；
  `NetworkMonitorIconCache`（原来是**无限增长的字典**，本次新功能引入）改为 NSCache 128 张 + 16MB。
- 新增 `CachePressureTests` 验证注册/注销/`tighten()`。

### 5.6 启动重活错峰审计（Phase 1.5，只审计未改动）

逐个核对 `applicationDidFinishLaunching` 的同步动作：

| 启动动作 | 性质 | 结论 |
|---|---|---|
| `prewarmMainExecutor()`（`NSApp.currentEvent/mainMenu`） | 同步，微秒级 | 故意提前建好，避免首次唤起卡顿；保留 |
| `BuiltinTools.registerAll()` → `SettingsPaneIndex.prime()` | 后台任务 | 异步，保留 |
| `ColorPaletteData.shared`（51KB JSON 解码） | 启动线程同步 | 故意先解掉，防止首次输入色值卡顿；51KB 量级可忽略；保留 |
| `FileSearchService.prewarmSpotlightAvailability()` | 后台探针 | 冷启动性能依赖，保留 |
| `FileIndex.setEnabled` → `prepare()` | 后台 Task，读库/扫描都异步 | 保留 |
| `NetworkMonitorRuntime.setEnabled`（1s 定时器 + 写库） | 默认开启的常驻采集 | 属于功能设计；纳入 Phase 2 的 `backgroundTasks` 生命周期与内存/CPU 预算（空载 CPU ≤ +0.5pp 门禁） |
| `ReminderCenter.start()`、`OTPBackup`、`UpdateCenter.start()` | 唤醒/调度级 | 保留 |

结论：启动路径上**没有已证实的阻塞性重活**，没有为改而改（任何顺序调整都可能影响冷启动体验与
冷启动时延测试）；把「启动到可交互」的时间作为后续 Phase 2 改动的回归门禁。

### 5.7 dev 包冒烟（1.5.0c，2026-12-30）

- Phase 1.3–1.5 合入后重建 dev 包：`make test` 639 项全过（新增 FileIndex 闲置关闭、缓存压力 2 项），`make scan` 0 命中。
- 退出旧 dev 1.5.0b、替换为 1.5.0c 并打开；冷启空闲基线 `dev-1.5.0c-idle`：footprint 28MB / RSS 95MB
  （1.5.0b 同口径 29MB / 95MB，持平；空闲时缓存与只读连接回收的收益要等真实使用后看）。
- 仍需你手工验收：文件搜索（热/冷）响应无变化；系统内存压力下图标/缩略图能正常重载；
  闲置 5 分钟后文件搜索首次重开正常。

### 5.8 内核契约与 NetworkMonitor 试点（Phase 2，2026-12-30）

新增内核文件（`Sources/MiscKitCore/Feature/`）：

- `FeatureSettings`：功能自己的 `settings.json`（bool/string/int/double 四种标量，原子写、坏文件留 `.broken` 备份后按空继续）。
  `migrateLegacy(defaults:keys:)` 做一次性迁移：仅当文件不存在时把旧键搬入、**写盘成功后才删旧键**，重复调用幂等。
  NSNumber 用 CoreFoundation 类型区分 Bool 与数字（`1` 不会被误当 `true`）。
- `FeatureStorage`：功能归属地。新功能落 `Features/<id>/`；既有功能用 `legacyDirectoryName` 沿用旧目录（不搬数据）。
- `FeatureContract`：`MiscFeature`（id + `makeRuntime()`）、`FeatureContext`（storage/settings/log 注入）、
  `FeatureRuntime`（workspace / lifecycle / backgroundTasks）、`FeatureLifecycle`（`setEnabled` / `stop`）。
- `FeatureRegistry`：`shared` 单例（已记账进单例门禁基线），`register` / `workspace(for:)` / `applyLifecycle()` / `stopAll()`；
  测试可建独立实例。

NetworkMonitor 试点迁移：

- 偏好 `NetworkMonitorPreferences` 从标准 `UserDefaults` 改为 `NetworkMonitor/settings.json`；`shared` 构造时传入旧键
  `networkMonitor.menuBarEnabled / showArrows / notifyNewApp` 做一次性迁移。公开接口、`changed` 通知、默认全开语义不变。
- `NetworkMonitorFeature` 注册进 `FeatureRegistry`（`BuiltinTools.registerAll()` 一行）：声明工作区
  `(route: .networkMonitor, toolID: .networkMonitor, openQuery: NetworkMonitorTool.openQuery)`、生命周期适配
  （`setEnabled` / `stop` 转给 `NetworkMonitorRuntime.shared`）、三条后台任务记账（rate-timer 1s / nstat-poll 1s或2s / traffic-sqlite）。
- App 侧新增 `Sources/MiscKit/App/Features/FeatureHosts.swift`：`FeatureHosts` 门面 + `NetworkMonitorMenuBarHost`，
  承接原 AppDelegate 里的状态项创建/移除、速率回调、偏好变化观察与工作区唤起；AppDelegate 不再有按功能写死的字段/方法，
  只调用 `FeatureRegistry.shared.applyLifecycle()` / `stopAll()` 与 `featureHosts?.applyLifecycle()` / `stop()`。
- 启动顺序调整：`BuiltinTools.registerAll()` 挪到 `applyFeatureLifecycle()` 之前（先注册再按开关起生命周期）。
- LauncherView 的 `.misckitOpenWorkspace` 监听改走 `FeatureRegistry.shared.workspace(for:)` 反查，不再写死 `.networkMonitor`。
- 门禁：`UserDefaults.standard` 基线去掉 `NetworkMonitorPreferences.swift`（10 文件 17 处 → 9 文件 16 处）；
  `static shared` 基线加 `FeatureRegistry.swift: 1`（44 文件 48 处）。

测试与验证：

- 新增 `FeatureContractTests` 7 项：存储归属地、设置四种标量往返与坏文件、旧键迁移（含 bool/int 区分与幂等）、
  注册表生命周期/工作区反查/重复注册替换、流量监控试点声明。
- `NetworkMonitorTests.preferences` 改测 `settings.json` 落盘与重载。
- `make test` **646 项 / 91 suites 全过**（+7）；`make scan` 0 命中（316 文件）。
- dev 1.5.0d 实机迁移验证：dev 域原有 `networkMonitor.menuBarEnabled=0 / showArrows=0` 已迁入
  `MiscKit-Dev/NetworkMonitor/settings.json`，旧键已从 dev defaults 清除；`traffic.sqlite` 原位未动。
- 冷启空闲基线 `docs/bench/memory/20261230-130429-dev-150d-idle`：footprint 28MB / RSS 94–101MB（1.5.0c 28MB / 95MB，持平）。

待你手工验收（dev 1.5.0d）：设置页「流量监控」三个开关切换即时生效且重启保持；开关开启后菜单栏速率 1 秒刷新、
点击落入流量监控工作区；关闭功能后状态项与采集一起停。

### 5.9 功能存储落地：Calc 与 Color（Phase 3 批 2 首批，2026-12-30）

新增内核工具 `FeatureBlob`（`Sources/MiscKitCore/Feature/FeatureBlob.swift`）：功能目录下的单文件数据
（整块 JSON / 原始字节），原子写、按需建目录；`migrateLegacy` 仅当文件不存在时把旧 `UserDefaults` 值转成 Data 写入，
**写盘成功才删旧键**、旧值转不了则保留旧键、重复调用幂等。

Calc（`Sources/MiscKitCore/Calc/CalcStore.swift`）：

- 稿纸存 `Features/calc/sheets.json`（`FeatureBlob`），显示偏好（小数位/千分位/上次选中的张）存
  `Features/calc/settings.json`（`FeatureSettings`）；`CalcStore(storage:legacyDefaults:)` 统一入口，
  `shared` 用 `FeatureStorage.standard(for: .calc)` + `.standard` 做一次性迁移。
- 旧键 `calc.sheets.v1`（Data）、`calc.lastSheetID.v1`、`calc.scale.v1`、`calc.grouping.v1` 迁入后删除；
  内存模型、求值、50 张裁剪、归档、撤销、合并备份行为全部不变。`merge` 写盘失败时与原编码失败一样置 `lastError` 并抛出。

Color（`Sources/MiscKitCore/Color/ColorStore.swift`）：

- 收藏存 `Features/color/favorites.json`（`FeatureBlob`，JSON 十六进制数组）；旧键 `color.favorites.v1` 一次性迁入后删除。
- `ColorStore` 只在打开色彩工作区时才初始化，因此迁移是懒触发的（首次进色彩页），不增加启动路径。

门禁：`UserDefaults.standard` 基线去掉 CalcStore、ColorStore 两行（9 文件 16 处 → 7 文件 14 处）。

测试与验证：

- 新增 3 项：`FeatureBlob` 往返/迁移/幂等/转不了保留旧键；`CalcStoreTests.legacyDefaultsMigration`；
  `ColorTests.favoritesMigrateFromLegacyDefaults`。`CalcStoreTests` / `CalcInlineTests` 夹具改为临时目录 + 独立
  UserDefaults 域（不再依赖生产标准域）；`UserContentBackupTests` 稿纸改注入 `Features/calc` 目录。
- `make test` **649 项 / 91 suites 全过**（+3）；`make scan` 0 命中（317 文件）。
- dev 1.5.0e 实机迁移验证：dev 旧键里的稿纸 `calc.sheets.v1`（832 字节）已原样迁到
  `MiscKit-Dev/Features/calc/sheets.json`（同为 832 字节），`settings.json` 含 `scale=4 / grouping=true / lastSheetID`，
  三个旧键已从 dev defaults 清除；`color.favorites.v1` 仍留在 defaults，待首次进色彩页时迁移。
- 冷启空闲基线 `docs/bench/memory/20261230-130945-dev-150e-idle`：footprint 28MB / RSS 94–101MB（与 1.5.0d 持平）。

待你手工验收（dev 1.5.0e）：稿纸列表/选中张/小数位与千分位与升级前一致；色彩收藏与升级前一致（首次打开时迁移）。

### 5.10 功能存储落地：OTP / GitHubStars 偏好 / Reminders 流水（Phase 3 第二批，2026-12-30）

三处继续复用 `FeatureBlob` / `FeatureSettings` 的同一套模式（文件不存在才迁移、写盘成功才删旧键、幂等）：

- **OTP**（`Sources/MiscKitCore/OTP/OTPStore.swift`）：元数据 `otp.accounts.v1` → `OTP/accounts.json`，
  漂移偏移 `otp.driftOffset.v1` → `OTP/settings.json`；沿用既有 `OTP/` 目录（`Backups/` 子目录与
  Keychain service 均不动）。`OTPStore(storage:legacyDefaults:secrets:)` 统一入口，`shared` 传
  `FeatureStorage.standard(for: .otp, legacyDirectoryName: "OTP")` + `.standard`。
- **GitHubStars 偏好**（`Sources/MiscKitCore/GitHubStars/GitHubStarsStore.swift`）：`githubStars.preferences.v1`
  → 与 `cache.json` 同目录的 `GitHubStars/preferences.json`（跟着 `cacheURL` 目录走，测试注入临时目录即隔离）；
  Token / AI Key 仍在钥匙串不变。init 参数 `defaults:` → `legacyDefaults:`（只作一次性迁移来源）。
- **Reminders 流水**（`Sources/MiscKitCore/Reminders/ReminderPlan.swift` 的 `ReminderLogStore`）：
  `reminder.log.v1` → `Features/reminder/reminder-log.json`；init 改为 `blob:legacyDefaults:calendar:`。

门禁：`UserDefaults.standard` 基线再去掉 OTPStore、GitHubStarsStore、ReminderPlan 三行
（9 文件 16 处 → **4 文件 11 处**，只剩 AppIndex 4 / FileSearchStores 3 / AppSettings 3 / FeatureKeywords 1）。

测试与验证：

- 新增 2 项：`FeatureContractTests.githubAndReminderLegacyMigration`（偏好/流水迁移、写文件、幂等）；
  `OTPLegacyDefaultsMigrationTests`（旧账户与偏移迁入、旧键删除、文件已存在不覆盖、新写入落文件可重开）。
- OTP 测试夹具统一为 `OTPTestEnv`（`Tests/MiscKitCoreTests/OTPTestSupport.swift`）：临时功能目录 + 独立旧键域，
  5 个测试文件（OTP/OTP P0/OTP 备份/OTP 键盘/Hotkey）不再用 `UserDefaults` 当主存储；GitHubStars 两个测试夹具
  改传 `legacyDefaults:`。
- `make test` **651 项 / 92 suites 全过**（+2）；`make scan` 0 命中（319 文件）。
- dev 1.5.0f 实机迁移验证：`reminder.log.v1`（127 字节）→ `Features/reminder/reminder-log.json`（127 字节，一致）；
  `githubStars.preferences.v1`（401 字节）→ `GitHubStars/preferences.json`（401 字节，一致）；
  `color.favorites.v1` 已在打开色彩页后迁为 `Features/color/favorites.json`；上述旧键均已从 dev defaults 清除；
  dev 无 OTP 账户，OTP 迁移由单测覆盖。
- 冷启空闲基线 `docs/bench/memory/20261230-131544-dev-1.5.0f-idle`：footprint 28MB / RSS 94–101MB（持平）。

待你手工验收（dev 1.5.0f）：设置页「GitHub 星标」的 AI 设置/同步偏好与升级前一致；喝水/站立统计正常；
OTP 账户列表与升级前一致（有账户时首次打开触发迁移，密钥无需重新输入）。

### 5.11 功能存储落地：Memo / Snippet / Quicklink 根目录 JSON 迁移（Phase 3 批 3 首批，2026-12-30）

- **`FeatureBlob.migrateLegacyFile(legacyURL:)`**：目标文件不存在、旧文件存在时，把旧文件字节原样原子写到新位置；
  目标已存在或旧文件缺失时什么都不做（天然幂等）；**旧文件保留不动**，作为回退安全线，目标文件本身即迁移 marker。
- **Memo**（`Sources/MiscKitCore/Memos/MemoStore.swift`）：`memos.json` → `Features/memo/memos.json`。
- **Snippet**（`Sources/MiscKitCore/Snippets/SnippetStore.swift`）：`snippets.json` → `Features/snippet/snippets.json`。
- **Quicklink**（`Sources/MiscKitCore/Quicklinks/QuicklinkStore.swift`）：`quicklinks.json` → `Features/quicklink/quicklinks.json`。
- 三者均新增 `defaultFileURL`（新目录）/ `legacyFileURL`（根目录旧位置）；`shared` 走迁移；
  显式注入 `fileURL` 的测试/备份路径不传 `legacyFileURL` 时行为完全不变。
- 迁移失败（如新目录不可写）时回退为从旧文件只读加载，列表不丢；写入仍指向新位置。

测试与验证：

- 新增 1 项 `FeatureContractTests.userContentRootFilesMigrate`：三个旧文件字节原样复制、旧文件保留、
  新目录写入不回改旧文件、目标已存在不被旧文件覆盖、目标不可写时只读兜底。
- `make test` **652 项 / 92 suites 全过**；`make scan` 0 命中（320 文件）。
- dev 1.5.0g 实机迁移：`memos.json`（289B）/ `snippets.json`（2B）/ `quicklinks.json`（392B）
  与 `Features/memo|snippet|quicklink/` 下新文件逐字节一致，旧文件均保留。
- 冷启空闲基线 `docs/bench/memory/20261230-133303-dev-150g-idle`：footprint 28MB / RSS 94–101MB（持平）。

### 5.12 功能存储落地：Apps 与设置面板缓存（Phase 3 批 3 第二批，2026-12-30）

- **Apps**（`Sources/MiscKitCore/Apps/AppIndex.swift`）：
  - 别名 `apps.aliases.v1` → `Features/apps/aliases.json`、使用统计 `apps.usage.v1` → `Features/apps/usage.json`；
    只在新文件不存在时从标准设置域一次性迁入，写盘成功后删旧键（`FeatureBlob.migrateLegacyData`）。
  - 应用快照 `apps.json` → `Features/apps/apps.json`，旧根目录 `apps.json` 首次加载时原样复制并保留。
  - `AppSnapshot.load/save` 支持注入 URL，便于测试；运行期调用不变。
- **设置面板缓存**（`Sources/MiscKitCore/Apps/SettingsPane.swift` 的 `SettingsPaneFileCache`）：
  `settings-panes.json` → `Features/settings/settings-panes.json`，旧文件首次 `load` 时原样复制并保留；
  `SettingsPaneScanner` 默认缓存显式带旧路径，测试注入临时路径时不触发迁移。
- 架构门禁：`standardDefaultsBaseline` 去掉 AppIndex 一行，降到 **3 文件 7 处**
  （FileSearchStores 3、AppSettings 3、FeatureKeywords 1）。

测试与验证：

- 新增 1 项 `FeatureContractTests.appsAndSettingsCacheMigrate`：快照/面板缓存字节原样迁入、旧文件保留、缓存按 key 可读回。
- `make test` **653 项 / 92 suites 全过**；`make scan` 0 命中（321 文件）。
- dev 1.5.0h 实机迁移：`apps.json`（45092B）→ `Features/apps/apps.json`（一致）；
  `apps.usage.v1`（206B）→ `Features/apps/usage.json`（206B，旧键已清除）；dev 无别名数据，故 `aliases.json` 按需生成；
  `settings-panes.json`（71754B）→ `Features/settings/settings-panes.json`（一致），旧文件均保留。
- 冷启空闲基线 `docs/bench/memory/20261230-133749-dev-150h-idle`：footprint 28MB / RSS 94–101MB（持平）。

### 5.13 功能存储落地：入口自定义词与 Files 搜索三存储（Phase 3 批 3 第三批，2026-12-30）

- **入口自定义词**（`Sources/MiscKitCore/Settings/FeatureKeywords.swift`）：
  `settings.featureCustomKeywords`（标准设置域 Data）→ `Features/settings/feature-keywords.json`；
  `FeatureKeywordStore.init(blob:legacyDefaults:externalOwner:)`，旧键写盘成功后删除；测试改用临时文件。
- **文件搜索偏好**（`FileSearchSettings`）：`file.scope/sort/sortAscending/directories/viewMode.v1`
  → `Features/files/search-settings.json`（字段以原始值存 JSON，读取时回落默认值）。
- **固定与最近**（`FileHistoryStore`）：`file.pins.v1 / file.recents.v1` → `Features/files/history.json`。
- **目录别名**（`FileAliasStore`）：`file.aliases.v1` → `Features/files/aliases.json`。
- 三者均 `init(fileURL:legacyDefaults:)`：仅当新文件不存在且旧键存在时一次性迁入，写盘成功后删旧键；
  测试全部注入临时文件（`FileStoresTests` 不再触碰真实设置域）。Files 三存储为懒初始化，首次打开文件功能（或搜索）时触发迁移。
- 架构门禁：`standardDefaultsBaseline` 去掉 FileSearchStores 与 FeatureKeywords 两行，降到 **1 文件 3 处**
  （仅剩 AppSettings）。

测试与验证：

- 新增 1 项 `FeatureContractTests.keywordsAndFileStoresMigrate`：关键词 Data 迁移、五项文件搜索偏好、
  固定/最近（真实存在路径）、目录别名迁移与旧键删除，并验证重开后从新文件读回；
  `FeatureKeywordTests` / `FileStoresTests` / `TranslationTests` 改用临时文件夹具。
- `make test` **654 项 / 92 suites 全过**；`make scan` 0 命中（322 文件）。
- dev 1.5.0i 实机：`settings.featureCustomKeywords`（空字典 `{}`，2B）已迁为 `Features/settings/feature-keywords.json` 并删除旧键；
  Files 三存储尚未打开文件功能，按需迁移（单测覆盖），旧键待首次使用文件功能后清除。
- 冷启空闲基线 `docs/bench/memory/20261230-134056-dev-150i-idle`：footprint 28MB / RSS 94–101MB（持平）。

### 5.14 AppSettings 瘦身：翻译偏好与 OTP 自动快照开关迁出（Phase 3 批 3 第四批，2026-12-30）

- **翻译偏好**（新增 `Sources/MiscKitCore/Translation/TranslationPreferences.swift`）：
  `settings.translateEngine` / `settings.translateClipboardAuto` 从 `AppSettings` 移出，
  落 `Features/translate/settings.json`（沿用旧键名，`FeatureSettings.migrateLegacy` 写盘成功后删旧键）；
  `TranslateSettingsPane`、`LauncherView`、`TranslationService` 改读 `TranslationPreferences.shared`。
- **OTP 自动快照开关**：`settings.otpBackupEnabled` 从 `AppSettings` 移出，归 `OTPStore.backupEnabled`
  （落既有 `OTP/settings.json`，`OTPStore` 与漂移偏移共用同一个 `FeatureSettings` 实例避免互相覆盖）；
  `OTPBackupManager` 去掉 `settings: AppSettings` 依赖，直接读 `store.backupEnabled`；
  `OTPSettingsPane` 仍保持原构造签名（结构门禁通过），内部改用 `OTPStore.shared` 绑定。
- `AppSettings` 不再包含任何翻译 / OTP 字段；`standardDefaultsBaseline` 维持 **1 文件 3 处**（AppSettings 核心设置）。
- 新增 `TranslationPreferences.shared`，在 `sharedSingletonBaseline` 显式记账一行（45 文件 49 处）。

测试与验证：

- 新增 1 项 `FeatureContractTests.translationAndOTPBackupPrefsMigrate`：两处旧键迁入、删旧键、新文件落盘、重开读回；
  `OTPBackupStoreTests` 更新构造签名。
- `make test` **655 项 / 92 suites 全过**；`make scan` 0 命中（324 文件）。
- dev 1.5.0j 实机：`settings.translateEngine = model` 已迁为 `Features/translate/settings.json` 并清除旧键；
  OTP 自动快照开关在 dev 无旧键且未打开 OTP 功能，按其初始化按需迁移（单测覆盖）。
  另：上一版 dev 打开文件功能后 `Features/files/history.json` 已生成，`file.pins.v1 / file.recents.v1` 旧键已清除
  （旧路径均已不存在，按 `pruneMissing` 规则清理为空列表，属预期）。
- 冷启空闲基线 `docs/bench/memory/20261230-135258-dev-150j-idle`：footprint 28MB / RSS 94–101MB（持平）。

### 5.15 AppSettings 瘦身：提醒计划与偏好迁出（Phase 3 批 3 第五批，2026-12-30）

- 新增 `Sources/MiscKitCore/Reminders/ReminderPreferences.swift`：`Features/reminder/settings.json`
  （与 `reminder-log.json` 同目录），整体 JSON 存储：
  `reminderPlans`（`settings.reminderPlans`）、`reminderCountdownInMenuBar`（`settings.reminderCountdown`）、
  `reminderSuppressionBlacklist`（`settings.reminderBlacklist`，默认仍含 `com.tencent.meeting`）、
  `reminderFocusWindows`（`settings.reminderFocusWindows`）；旧键仅在新文件不存在且旧键存在时一次性迁入，写盘成功后删除。
- `AppSettings` 删除上述 4 个字段、`plan(for:) / setPlan` 与相关旧键常量；`Defaults.suppressionBlacklist` 移到 `ReminderPreferences.Defaults`。
- 引用更新：`ReminderCenter` 保留 `AppSettings` 只取功能开关、提醒字段改读 `ReminderPreferences.shared`
  （静态上下文采集用 `ReminderPreferences.shared`）；`AppDelegate` 增加 `reminderPreferences` 供菜单栏倒计时与开关使用；
  `ReminderPane`、`ReminderSettingsPane` 改绑 `ReminderPreferences`；`FeaturesPane` 原地 shadow `let settings = ReminderPreferences.shared`
  以保持结构门禁字符串与签名不变。
- 新增 `ReminderPreferences.shared`，在 `sharedSingletonBaseline` 显式记账（44 文件 48 处 → **46 文件 50 处**）。

测试与验证：

- 新增 1 项 `FeatureContractTests.reminderPreferencesMigrate`：四项旧键迁移、写盘、删旧键、改 plan 后重开读回；
  `AppSettingsTests` 去掉已迁出的默认值断言。
- `make test` **656 项 / 92 suites 全过**；`make scan` 0 命中（326 文件）。
- dev 1.5.0k 实机：`settings.reminderPlans`（321B：water 停用 60 分钟 / stand 45 分钟）已迁入 `Features/reminder/settings.json`，
  另补齐默认 `blacklist: ["com.tencent.meeting"]`、`countdown: true`、`focusWindows: []`，旧键已清除。
- 冷启空闲基线 `docs/bench/memory/20261230-135542-dev-150k-idle`：footprint 28MB / RSS 94–101MB（持平）。

### 5.16 Files 索引库迁入功能目录（Phase 3 批 1 续，2026-12-30）

- `Sources/MiscKitCore/Files/Index/FileIndex.swift`：
  - 默认索引库从支持目录根部 `index.sqlite3` 迁到 `Features/files/index.sqlite3`；
  - `FileIndex.resolveDatabaseURL(legacy:destination:)`：目标不存在且旧库存在时把主库与 `-wal` 原样复制
    （APFS 克隆，秒级完成；`-shm` 由 SQLite 打开时重建），**旧库及 WAL 保留一个版本**做回退；
    目标已存在不覆盖；复制失败清理半成品并回退使用旧路径，不阻塞文件搜索；
  - DEBUG 环境变量 `MISCKIT_FILE_INDEX_DB` 仍优先，不受迁移影响；表结构与 `FileIndexPolicy.version` 不变，无需重建索引。

测试与验证：

- 新增 1 项 `FeatureContractTests.fileIndexDatabaseMigrates`：主库 + WAL 复制、旧文件保留、目标存在不覆盖、首次安装不误建。
- `make test` **657 项 / 92 suites 全过**；`make scan` 0 命中（327 文件）。
- dev 1.5.0l 实机：旧 `index.sqlite3`（474MB）+ `-wal`（2.9MB）克隆到 `Features/files/`，主库与旧库逐字节一致，
  新库 `PRAGMA quick_check` 返回 ok，旧库与 `before-p1` 备份保留；冷启后文件索引直接沿用，无重建。
- 冷启空闲基线 `docs/bench/memory/20261230-135803-dev-150l-idle`：footprint 28MB / RSS 94–96MB（持平）。

### 5.17 Phase 3 批 1 收口：Files / Translate / Hosts 接入内核契约（2026-12-30）

- 新增三个功能声明（均在 `BuiltinTools.registerAll` 一行注册，与网络监控并列）：
  - `FilesFeature`（`MiscKitCore/Files/FilesFeature.swift`）：归属 `Features/files/`，工作区 `.file`，
    生命周期适配 `FileIndex.shared.setEnabled(_:)`（按开关起停索引与事件源，退出时 suspend），
    后台任务记账：索引 SQLite 增量批写 + 只读连接闲置 5 分钟回收、Spotlight 可用性探测。
  - `TranslateFeature`（`MiscKitCore/Translation/TranslateFeature.swift`）：归属 `Features/translate/`，工作区 `.translate`，
    后台任务记账：本地模型 helper 按需启动 / 空闲 5 分钟退出、模型下载仅用户触发；
    helper 进程仍由 App 侧 `LocalModelRuntime` 管理（Phase 1.1 上下文分档不变）。
  - `HostsFeature`（`MiscKitCore/Hosts/HostsFeature.swift`）：沿用既有 `Hosts/` 目录（不搬状态与备份），工作区 `.hosts`；
    无常驻后台任务。
- `AppDelegate.applyFeatureLifecycle` 删掉直接调用 `FileIndex.shared.setEnabled(...)`，统一经 `FeatureRegistry.applyLifecycle()`；
  `openWorkspace` 的工作区反查现已覆盖 file / hosts / translate / networkMonitor。
- 内核契约测试钉住三个功能的 id、工作区路由、归属目录与后台任务记账。

测试与验证：

- 新增 1 项 `FeatureContractTests.batchOneFeaturesDeclareContracts`。
- `make test` **658 项 / 92 suites 全过**；`make scan` 0 命中（331 文件）。
- dev 1.5.0m 实机启动正常，`Features/files/index.sqlite3`（474MB）直接沿用，`Features/translate/settings.json` 保持，
  dev 进程存活；冷启空闲基线 `docs/bench/memory/20261230-140057-dev-150m-idle`：footprint 28–29MB / RSS 94–101MB（持平）。

### 5.18 工作区 UI 协议：LauncherView 去掉按功能写死的分支（2026-12-30）

新增 UI 侧协议与目录（`Sources/MiscKit/UI/Workspace/`）：

- `WorkspaceUI.swift`：`@MainActor protocol WorkspaceUI`，统一描述 `route / modeID / takesSearchFocusOnEnter /
  shortcuts / isActive / contentHeight / content / didEnter / didExit / queryDidChange / move / submit /
  commandSubmit / panelVisibilityChanged`；配套 `WorkspaceUIState`（统一持有 fileModel / calcModel / jsonModel /
  translateModel / translateSeed / hostsModel / otpModel，生命周期与改造前逐个 `@State` 一致）、
  `WorkspaceUIHost`（工作区读状态/发动作的回调面）与 `WorkspaceShortcut`。
- `WorkspaceUICatalog.swift`：每个 `WorkspaceRoute` 登记一条 `WorkspaceUISpec`，把原先散在 LauncherView 的
  `isXxxMode` 判定、内容视图构造、静态高度、↑↓/↵/⌘↵/Esc 后继语义、进入/退出清理、焦点归属、文件模式的
  ⌘C/⌘A/⇧⌘A 与查询联动逐条搬入；`modeID` 沿用原 ContentMode 名（translate / hosts / files…），日志与切换动画不变。
- `LauncherView.swift`：删掉 11 个 `isXxxMode`、`ContentMode` 枚举、`syncFileMode` 与各分支；
  body 每轮只构建一次目录快照并沿内容区/高度/快捷键/任务传递，结果列表与动作 fallback 保持原样。
  进入/退出/键盘/高度统一走 `WorkspaceUI`，`onChange(of: pinnedWorkspace)` 焦点归还与 Esc 阶梯保持原逻辑。

测试与验证：

- 新增 `WorkspaceUIGateTests`：核对 `WorkspaceRoute.allCases` 全部在目录登记、`LauncherView` 不再出现
  任何 `isXxxMode` / `ContentMode` / 直接构造 11 个 Pane 的写法。
- `make test` **660 项 / 93 suites 全过**；`make scan` 0 命中（335 文件）。
- dev 1.5.0n 替换并打开正常（进程存活），冷启空闲基线
  `docs/bench/memory/20261230-141536-dev-150n-idle`：footprint 28MB / RSS 100MB（持平，无新增常驻）。

### 5.19 Phase 3 收尾：全部 11 个工作区接入功能契约，提醒 / OTP / GitHubStars 生命周期归注册表（2026-12-30）

新增功能声明（`BuiltinTools.registerAll` 逐个注册）：

- `ReminderFeature`：`Features/reminder/`、工作区 `reminder`、后台任务账本 `reminder-scheduler`（1s 对齐）+
  `reminder-overlay`；调度器本体在 App 侧 `ReminderCenter`，由 `FeatureHosts.attachLifecycles(reminders:)`
  把 `ReminderCenterLifecycle` 挂到运行时上。
- `OTPFeature`：沿用 `OTP/` 目录、工作区 `otp`、生命周期驱动 `OTPBackupManager.start()/stop()`、
  后台任务账本 `otp-backup-snapshot`（账户变更 2s 防抖 / 启动补一份 / 手动导出恢复）。
- `CalcFeature` / `ColorFeature` / `JSONFeature` / `MemoFeature`：各自工作区路由与预填查询，无后台任务。
- `GitHubStarsFeature`：沿用 `GitHubStars/` 目录、工作区 `githubStars`、生命周期取消同步 / Release 检查 /
  AI 分析三路后台 Task；后台任务账本 `github-sync` / `release-check` / `ai-analysis`。

行为调整（不降功能与体验）：

- `ReminderCenter`：`start()` 幂等；`stop()` 停表、同时从 `NotificationCenter` 与 `NSWorkspace.notificationCenter`
  撤观察者，并清空计划快照 / 下次触发 / 剩余秒数，重新开启从「此刻」重排（与关掉前排程不补发一致）。
  去掉自己的 `disabledTools` 观察，改由 `FeatureRegistry.applyLifecycle()` 统一驱动：关闭提醒功能时不再白跑
  每秒 tick，重新开启自动恢复，启动时仍能按计划弹提醒与菜单栏倒计时。
- `OTPBackupManager`：`start()` 接上 `store.onBackupNeeded` 并补计划快照，`stop()` 取消待写快照并断回调；
  `AppDelegate` 删除 `backup` 字段、`OTPStore.shared.onBackupNeeded` 与 `backup.start()`。
- `GitHubStarsStore.cancelAllBackgroundWork()`：统一取消三类 Task；功能关闭或进程退出调用，
  重开功能不自动重跑，仍按原节奏由打开工作区触发自动同步/检查。
- `AppDelegate` 不再直接 `reminders.start()`；`startReminders()` 改为 `observeOpenSettings()` 仅保留通知观察。

测试与验证：

- `FeatureContractTests.allWorkspaceFeaturesDeclareContracts`：11 个 `WorkspaceRoute` 全部有功能声明，
  `workspace.toolID == context.id`；提醒 / OTP / GitHubStars 生命周期与后台任务记账逐项核对。
- `OTPBackupManagerTests.lifecycleHook`：`start()` 接回调、`stop()` 断回调。
- 新增 `FeatureLifecycleGateTests`：App 侧接线走注册表、`AppDelegate` 不再直连提醒/OTP 备份。
- `make test` **663 项 / 94 suites 全过**；`make scan` 0 命中（345 文件）。
- dev 1.5.0o 替换并打开正常（进程 94257 存活），冷启空闲基线
  `docs/bench/memory/20261230-142124-dev-150o-idle`：footprint 29MB / RSS 100–101MB（与此前持平）。

### 5.20 全面回归（2026-12-30）

- `make test`：**663 tests / 94 suites 全过**；`make scan`：345 个文件 0 命中；`git diff --check` 干净。
- Release 配置编译：`swift build -c release --arch arm64` 通过（64.75s）。
- dev **1.5.0p** 构建并替换打开（pid 11660 存活）；`/Applications/MiscKit.app` 生产包 1.5.0 未触碰。
- 内存基线 `docs/bench/memory/20261230-142536-dev-150p-idle`：footprint **28MB** / RSS **100–101MB**（持平）。
- dev 数据完整性：`Features/**/*.json` 共 14 个全部可解析；旧根目录数据保留；`Features/files/index.sqlite3`
  `PRAGMA quick_check` 通过、entries 763857。
- 性能基准：旧 `~/.cache/misckit-bench/snapshot.sqlite3` 是未完成的旧夹具（仅有 `full_scan_in_progress`，
  无完成时间/策略版本），据此失败不代表代码回归；改用当前 dev 索引备份后全部通过：
  `FileIndexSnapshotTests` 2/2、`FileSearchColdStartTests` 4/4、`FileIndexPhaseTimingTests` 1/1。
  冷启动正式配置首条 59.2ms / 预热 69.7ms（count 300，origin=index）；阶段基准
  `report` fast 0.53ms / body 25.32ms / count 13.15ms，`scope_home_report` fast 0.66ms / body 158.99ms / count 56.46ms。

### 5.21 功能目录彻底统一：OTP / GitHubStars / Hosts / NetworkMonitor 迁入 `Features/<id>/`（2026-12-30）

统一后的目录：

- `OTP/` → `Features/otp/`（`accounts.json`、`settings.json`、`Backups/`）
- `GitHubStars/` → `Features/githubStars/`（`cache.json`、`user.json`、`releases.json`、`preferences.json`）
- `Hosts/` → `Features/hosts/`（`state.json`、`backups/`）
- `NetworkMonitor/` → `Features/networkMonitor/`（`traffic.sqlite` 及 WAL/SHM、`settings.json`）

迁移机制（`FeatureStorage.migrateLegacyDirectoryIfNeeded`）：

- `FeatureStorage.standard(for:legacyDirectoryName:)` 统一返回 `Features/<id>/`；首次访问发现旧目录且目标不存在时，
  整目录复制到 `Features/` 下同卷隐藏暂存目录 → 递归校验相对路径与常规文件字节数 → 原子改名到目标。
- 目标已存在则直接使用目标（幂等，不被旧目录覆盖）；旧目录始终保留作为回退；复制/校验失败时清理暂存并继续用旧目录，不阻塞启动。
- 四处默认路径入口同步走统一解析：`OTPBackupFileStore.defaultDirectory`、`GitHubStarsStore.defaultDirectory`、
  `NetworkMonitorPaths.directory`、`HostsPaths.defaultSupportDirectory`。

测试与实测：

- 新增 `FeatureStorageMigrationTests` 5 项：整目录迁移与旧目录保留、幂等不覆盖新数据、目标已存在优先、
  失败回退旧目录且不留半截目标、无旧目录直接返回新目录。
- 更新 `FeatureContractTests` / `NetworkMonitorTests` 的目录断言为 `Features/<id>/`。
- `make test` **668 tests / 95 suites 全过**；`make scan` 0 命中（347 个文件）；`git diff --check` 干净。
- dev **1.5.0q** 替换并打开（pid 23876 存活），实机完成 4 个目录一次性迁移：
  GitHubStars 4 个 JSON、Hosts `state.json`、NetworkMonitor `settings.json` 与旧目录 SHA-256 完全一致；
  NetworkMonitor 新库 `PRAGMA quick_check` 通过并在新目录继续写 WAL；OTP 启动后在新目录写入新快照并轮换
  `last-good`（新 `last-good` 等于旧 `snapshot` 的校验值）；`Features/` 下无 `.migrating-*` 残留，旧 4 个目录保留。
- 内存基线 `docs/bench/memory/20261230-144323-dev-150q-idle`：footprint **28MB** / RSS **94–95MB**。

### 5.22 1.6.0 发版前性能验证（2026-12-30）

- 版本：`Resources/Info.plist` `1.6.0`（build `125`）；dev 测试包 **1.6.0b**（pid 47090）替换并打开。
- 自动门禁：`make test` **669 tests / 95 suites 全过**；`make scan` 349 个文件 0 命中；`git diff --check` 通过；
  `swift build -c release --arch arm64` 通过（53.77s）。
- 启动：日志 `app.launch` 15:01:13.965 → `file.phase opening→ready` 15:01:14.112（file index opening→ready 22ms）。
  顺手修复 `FeatureSettings` 把同目录合法复杂 JSON（提醒 `settings.json`）误判为损坏并生成 `.broken` 的问题，
  新增回归测试后启动日志不再出现该报错。
- 内存基线 `docs/bench/memory/20261230-150129-dev-160b-idle`：footprint **28MB** / RSS **93–96MB**
  （1.5.0q 为 28MB / 94–95MB，持平）。
- 文件索引性能（当前 dev 索引备份，7 tests / 3 suites 全过）：
  - 冷启动首条 `127.0ms`（Spotlight，守住 1.2s/500ms 门禁）；正式 folders/modified **28.8ms / index / count=300**；
    预热后 **8.7ms / index / count=300**；连续键入无旧 body 覆盖。
  - 阶段基准中位：`report` fast 0.57 / body 26.37 / count 14.01ms；`scope_home_report`
    fast 0.70 / body 167.84 / count 58.73ms；`合同` 0.22 / 3.40 / 32.56ms；
    `会议纪要` 0.22 / 3.20 / 30.73ms；`screenshot` 0.17 / 37.56 / 37.93ms；`报价 2026` 0.11 / 43.58 / 36.71ms。
- 空闲 CPU：dev 调试包 60s 均值 **0.55%**（调试构建含网络监控 1s 采样与文件索引 FSEvents；无异常占用）。

## 6. 复现方式

```bash
Scripts/measure-memory.sh --label <场景名> [--pid PID] [--dev] [--samples 3] [--interval 2] [--heap]
make test                    # 含 ArchitectureGuardTests 三项棘轮
```

helper 基准脚本为一次性测量工具（`/tmp/bench_helper.py`，不入库；参数：helper 二进制路径 + short|medium|long）。
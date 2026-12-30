# MiscKit

[![Latest Release](https://img.shields.io/github/v/release/gexiaosen/MiscKit?label=Download)](https://github.com/gexiaosen/MiscKit/releases/latest)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-blue)](LICENSE)
[![macOS 14+](https://img.shields.io/badge/platform-macOS%2014%2B-black)](#compatibility)
[![Swift 6.2](https://img.shields.io/badge/Swift-6.2-F05138)](https://swift.org)
[![arm64 + Intel](https://img.shields.io/badge/arch-arm64%20%7C%20Intel-silver)](#compatibility)

[English](#english) · [简体中文](#简体中文)

---

## English

A native macOS launcher and all-in-one glass-panel utility suite built with Swift 6.2 and SwiftUI — zero external Swift package dependencies, with two audited exceptions: [Sparkle 2](https://github.com/sparkle-project/Sparkle) for auto-updates, and the vendored Argon2 reference C implementation used only for encrypted OTP backup key derivation. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

### Compatibility

- **Architecture**: **Apple Silicon (`arm64`) and Intel (`x86_64`)** — shipped as two separate builds, no universal binary.
- **macOS Version**: Compatible with **macOS 14.0+**, developed on **macOS 27**. Liquid Glass is used on macOS 26+; macOS 14/15 fall back to system materials. Current release coverage must be recorded in the [release acceptance checklist](docs/release-acceptance.md); compilation alone is not an Intel or older-macOS runtime pass.
- **Intel Note**: Intel builds cover **macOS 14–26** (macOS 27 no longer supports Intel Macs).

### Download, First Launch & Auto-Update

**[Download the latest release](https://github.com/gexiaosen/MiscKit/releases/latest)** — Apple Silicon: grab `MiscKit-vX.Y.Z-arm64.dmg`; Intel: grab `MiscKit-vX.Y.Z-x86_64.dmg`. Then drag the app to `Applications`.

Releases are distributed outside the App Store without Apple notarization, so the **first launch** requires a one-time Gatekeeper override:

```bash
xattr -cr /Applications/MiscKit.app
```

…or open **System Settings → Privacy & Security** and click **Open Anyway**.

**Auto-updates** are built in via Sparkle 2: the app silently checks the release feed once a day; when a newer version is found, a red badge appears on **Settings → About** (no popup, no interruption). Use **Check for Updates…** in the menu bar to review and install with release notes. Update archives are EdDSA-signed, so the entire update chain works without an Apple Developer Program membership.

### Built-in Tools

All tools live inside a single translucent launcher panel (`⌥Space` / `⌥Z` or double-tap modifier, configurable in Settings):

- **App Launcher**: Search and launch installed apps (English, Chinese, Pinyin, and custom aliases) + quick actions (Quit, Force Quit, Relaunch, Reveal in Finder, Terminal).
- **File Search**: Spotlight & filesystem search with quick scopes (`file`), previews, Finder/Terminal actions, and trash support.
- **Meeting Codes**: Recognizes meeting codes and invite links from typed text or recent clipboard.
- **OTP Authenticator**: TOTP/HOTP, Steam Guard and Battle.net codes with Keychain-backed secret storage, QR/screenshot/screen-selection/migration import, imports from Aegis, 2FAS (plain and encrypted), Bitwarden, Authenticator (plain and v3 encrypted) and password-manager CSV, optional local letter badges, authenticated setup-key/QR view, time-drift calibration, key-age reminders, a 30-day recently-deleted bin, clipboard auto-clear at the code's period end, plus encrypted local snapshots, a one-click last-good restore, and password-protected portable backups.
- **Scratchpad Calculator (`Calc`)**: Multi-sheet live math, variables, constants, units, and percentage expressions (`calc`). Typing a complete expression in the launcher offers a calculation entry — Enter adds it to the active scratchpad and focuses that row; if no active sheet exists, a new one is created. Inside the scratchpad, Enter carries the current result (without grouping) to the next row, and clicking a result copies it with a confirmation toast. Using `=` forces calculation for pure-number or date-like input.
- **GitHub Stars Manager**: Sync starred repositories with a personal access token stored only in the macOS Keychain (smart/incremental/full sync modes, full-sync cycle, auto-sync interval). Workspace views for repositories, tags, release updates and settings; list/card views plus a note-card layout for the Noted smart view, smart views (tagged, noted, subscribed, recent 30 days), prefix search, multi-facet filters and batch actions; repository detail with README, notes, release list and previous/next navigation; custom tags with color, icon, ordering and repository assignment; right-click unstar on list/card views (requires Starring write access, confirms first, then updates GitHub and local cache); release subscriptions managed in-page with unread tracking, asset grouping and platform filtering. Settings cover sync, display and release update checks. See [SECURITY.md](SECURITY.md) for network details.
- **Translation**: Local-first offline translation using the on-demand Hy-MT3 1.8B model (about 1.3 GB, downloaded from Translation settings on Apple silicon and run by a bundled llama.cpp helper). Copy natural-language text and summon the panel to see its translation inline, or type `translate` to open a panel workspace for longer and multi-line text with language selection, streaming output, swap and copy. The helper starts only when translating and exits after 5 minutes idle, when the feature is turned off, or when the model is deleted; the model file stays on disk until you delete it. System Translation (macOS 15 or later) remains an optional engine. No third-party translation pages, API keys or accounts; Intel Macs use System Translation on macOS 15+, and macOS 14 is shown as unavailable in Settings.
- **Network Monitor**: Built-in traffic monitor (`net` / `traffic` / `流量`). The menu bar item shows live upload and download rates as two rows by default; clicking it opens the in-panel workspace with live rates, a 60-second sparkline, active apps, ranking by day range or a chosen date, 1-hour / 24-hour traffic curves and monthly reports. Totals are broken down by app (outermost `.app`, CLI and system processes) with "Other" and "Unrecorded" buckets. Optional local notifications fire when a new app first goes online. Everything stays on the machine: it reads local network interface and per-connection counters and stores statistics in a local SQLite database; it makes no network requests. If per-app counters are unavailable on a given system, it degrades to total rates only.
- **Memos & Text Snippets**: Searchable plain-text notes with pin/unpin, save status and character count, plus keyword snippets; `{clipboard}` is read only when that snippet is actually copied, never during search or preview.
- **Health Reminders**: Configurable water & stand intervals, active hours, weekday/weekend rules, full-screen / gentle overlays, and menu bar countdowns.
- **Hosts Manager**: Multi-section Base + Overlay `/etc/hosts` editing, drag-and-drop overlay ordering, line-level toggles, validation, diff preview, automatic backups, and atomic privileged apply.
- **System Actions & Settings Panes**: Lock screen, sleep, display sleep, volume presets, media playback, trash, and deep-links into macOS System Settings panes.
- **Quicklinks & Dictionary**: Custom URL templates (`{q}`) and built-in macOS Dictionary lookup (`dict`).
- **Feature Settings & Custom Keywords**: `Settings → Features` provides search, filter and two-column cards; all 18 built-in tools open a detail page with usage notes, an example and a master switch. 16 tools support read-only default launcher keywords plus user-added keywords; apps and files stay search-first with optional shortcut words, while snippets and quicklinks bind keywords to individual entries.

### Language Switching

- Supports **Follow System**, **English**, and **简体中文**.
- Switch live without restarting in **Settings → General → Language** (`Cmd+,`).
- Search keywords always accept English, Chinese, and Pinyin simultaneously regardless of the active UI language.

### Build, Test & Install

Build artifacts must reside outside iCloud-synced `~/Documents` directories (file-provider xattrs break `codesign`). The `Makefile` defaults `SCRATCH` to `~/.cache/misckit-build`:

```bash
make build                      # Debug build (arm64; use ARCH=x86_64 for Intel)
make test                       # Run unit tests (swift test --arch arm64)
make scan                       # Run secret scan self-test + repo scan
make app CONFIG=debug           # Build Debug bundle (app.misckit.MiscKit.dev)
make app CONFIG=release         # Build Release bundle (app.misckit.MiscKit)
make install                    # Build Release, quit old instance, install to /Applications
```

You can also invoke `swift` directly:

```bash
swift build --arch arm64 --scratch-path "$HOME/.cache/misckit-build"
swift test  --arch arm64 --scratch-path "$HOME/.cache/misckit-build"
```

### Data Storage

- **Global Preferences, Panel & Hotkeys**: `UserDefaults`.
- **Per-Feature Data & Settings**: each feature owns one directory under `~/Library/Application Support/MiscKit/Features/<feature-id>/` for Release (`MiscKit-Dev/Features/<feature-id>/` for Debug). Small settings and lists are JSON (for example `Features/calc/sheets.json`, `Features/memo/memos.json`, `Features/githubStars/cache.json`, `Features/otp/Backups/`); large or query-heavy stores use SQLite (`Features/files/index.sqlite3`, `Features/networkMonitor/traffic.sqlite`). Existing data from older layouts is migrated automatically on first launch and the old directory is kept as a fallback. Uninstalling the Dev app must never delete the Release directory.
- **OTP Secrets & GitHub Token**: Stored strictly in the macOS Keychain; plaintext JSON metadata stores only account identifiers and display labels (no secrets). The GitHub token uses `app.misckit.github-stars` (with `.dev`/`.cli` variants); it never enters cache, user data, backups, logs or error messages.
- **User Content Backups**: **Settings → Data & Permissions → Data Backup** exports memos, snippets, quicklinks, scratchpad sheets and GitHub user data (tags, aliases, notes, release subscriptions and read states) to a user-selected, versioned plaintext JSON file (64 MiB limit, format v2; v1 files remain readable). Restore validates the whole file, previews additions, then merges only new IDs/keywords; conflicts keep local content and retries do not duplicate imported items. OTP secrets, Hosts, settings, indexes, the GitHub token and repository/release caches are excluded.
- **OTP Backups**: Local snapshots are AES-256-GCM encrypted under a random 32-byte key kept in Keychain, written to `~/Library/Application Support/MiscKit/Features/otp/Backups/otp-snapshot.mkbak` atomically with `0600`/`0700` permissions and one `last-good` copy. Portable exports use Argon2id (`t=3`, `m=64 MiB`, `p=1`) plus AES-256-GCM, and require Touch ID / device password before export or restore. The payload contains OTP metadata, all secrets, notes, drift offset and trash; it does not contain hotkeys, Hosts, file indexes, or UI settings.

### Security Model & Privacy

- **OTP Secrets**: Stored strictly in the macOS Keychain via `SecItem*` APIs; account metadata JSON stores only non-secret identifiers and labels. Copied OTP codes are marked concealed/transient and cleared at the code's period end (capped at 60 seconds) by `ClipboardGuard`.
- **Privileged Writes (`Hosts`)**: Writing `/etc/hosts` always creates a timestamped local backup first and performs atomic writes via system administrator authorization (`osascript`), never storing or caching credentials.
- **Minimal Network**: The only background request is the Sparkle update check — once a day against the GitHub Releases feed, EdDSA-verified. GitHub Stars contacts `api.github.com` over HTTPS only for token validation, sync (on connect/open per preference, manual sync, or auto-sync interval), release update checks and loading README/release lists; the token is sent only to `api.github.com` and redirects off that host are rejected. Local translation downloads the Hy-MT3 model only when you click Download Model in Translation settings, from ModelScope (Hugging Face as fallback) over HTTPS with SHA-256 verification; translation runs locally in the bundled helper and never sends text to third parties. Optional System Translation uses Apple's Translation framework and lets macOS download language packs. Third-party translation websites are never loaded. Network Monitor makes no network requests: it only reads local interface and per-connection counters on the Mac and writes to a local SQLite database. The current UI makes no AI analysis requests. No analytics, no telemetry, no other network activity. OTP backups never upload themselves; screen QR capture and local letter badges never leave the machine.
- **Permissions**: Input Monitoring only for optional double-tap summon; Screen Recording only when the user chooses a QR code from the screen (one capture, memory only). Camera and Accessibility are not requested. See [SECURITY.md](SECURITY.md).
- **Backup Threat Model**: A local snapshot cannot move to another Mac; it protects against accidental deletion, bad imports, and local rollback. A password-protected export is the disaster-recovery path. Neither protects against malware already running as the user.
- **Release Verification**: Automated secret scan (`Scripts/scan-secrets.sh`) is enforced in CI and build packaging.
- **Vulnerability Disclosure**: Please report security vulnerabilities privately via GitHub Security Advisories or maintainer contact rather than public issues.

### Development Guidelines

1. **Localization (`L10n`)**:
   - User-visible strings are defined in `Sources/MiscKitCore/Resources/Localizable.xcstrings` (both `en` and `zh-Hans`) with typed accessors in `Sources/MiscKitCore/Localization/L10n.swift`.
   - Preserve trilingual search keywords (`zh` + `en` + `pinyin`) across launcher tools and actions regardless of active UI language.
   - Use `@Environment(\.appLanguage)` in SwiftUI views for dynamic zero-restart language updates.
2. **Design System & Accessibility Audits**:
   - Use semantic `Theme.*` colors (never raw `.red` / `.orange`, `Color.red` / `Color.orange`, or `Theme.tertiaryText`).
   - Use `Type.*` font tokens; keep `ContrastAuditTests` and `TypeGateTests` passing.
3. **Security & Privacy Hygiene**:
   - Never commit real paths, emails, domains, internal IPs, keys, or personal data. Use RFC 2606 domains (`example.test`, `example.com`) in tests.
   - Run `make scan` before every commit.

### Releasing (maintainers)

1. Complete `make scan`, the full `make test`, a local dev build, and the applicable [release acceptance checklist](docs/release-acceptance.md). Do not tag from an unverified working tree.
2. Bump `CFBundleShortVersionString` and `CFBundleVersion` (numeric, strictly increasing) in `Resources/Info.plist`.
3. Add a `## [X.Y.Z]` section at the top of `CHANGELOG.md` describing what changed since the previous release. This section becomes the GitHub Release notes verbatim — the first release documents every feature, later ones only the delta.
4. Commit, then `git tag vX.Y.Z && git push --tags`.

CI runs the secret scan, tests, packages separate dual-architecture DMGs, verifies the Sparkle EdDSA key pair, creates the GitHub Release and uploads `appcast.xml`. When the Apple signing certificate secrets are configured, both architectures must carry that stable identity; otherwise CI explicitly falls back to ad-hoc signing and warns that folder/Keychain grants may be requested again. Neither path is Apple-notarized.

### License

Licensed under the **GNU General Public License v3.0 (GPL-3.0)**. See [LICENSE](LICENSE) for details.

---

## 简体中文

原生 macOS 玻璃面板启动器与效率工具套件，基于 Swift 6.2 与 SwiftUI 构建——零第三方 Swift 包依赖；有两处经过审计的例外：自动更新框架 [Sparkle 2](https://github.com/sparkle-project/Sparkle)，以及仅用于 OTP 加密备份密钥派生的 Argon2 参考 C 实现（vendored）。详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

### 系统与硬件兼容性

- **芯片架构**：**同时支持 Apple Silicon（`arm64`）与 Intel（`x86_64`）**，分两个安装包发布，不做 universal 单包。
- **系统版本**：**兼容 macOS 14.0+**，在 **macOS 27** 环境开发。macOS 26 及以上使用 Liquid Glass；14/15 回退为系统材质面板。每次发布的实际覆盖以[发布验收清单](docs/release-acceptance.md)为准，编译通过不等于 Intel 或旧系统实跑通过。
- **Intel 说明**：Intel 版适用于 **macOS 14–26**（macOS 27 起苹果不再支持 Intel 机型）。

### 下载、首次打开与自动更新

**[下载最新版本](https://github.com/gexiaosen/MiscKit/releases/latest)**：Apple 芯片选 `MiscKit-vX.Y.Z-arm64.dmg`，Intel 选 `MiscKit-vX.Y.Z-x86_64.dmg`，将 app 拖入「应用程序」。

由于不经 App Store 分发、未做苹果公证，**首次打开**需要一次性绕过 Gatekeeper：

```bash
xattr -cr /Applications/MiscKit.app
```

或在 **系统设置 → 隐私与安全性** 中点击「仍要打开」。

内置 **Sparkle 2 自动更新**：每日静默检查一次 Release feed，发现新版本仅在 **设置 → 关于** 行点亮小红点，不弹窗不打扰；通过菜单栏「检查更新…」或「关于」页按钮查看更新说明并安装。更新包经 EdDSA 签名验证，无需苹果开发者账号即可实现完整更新闭环。

### 内置工具

所有功能集成在同一个玻璃面板中（默认快捷键可在 **设置 → 快捷键** 自定义，支持组合键与双击修饰键唤起）：

- **应用直达**：支持英文、中文、拼音与自定义别名搜索，支持退出、强制退出、重启、在访达显示、终端打开等行内动作。
- **文件搜索**：结合 Spotlight 与本地索引快速检索文件与目录，支持范围过滤、预览与移至废纸篓。
- **会议号识别**：自动识别文本或剪贴板中的会议号与入会链接。
- **OTP 验证码**：基于系统钥匙串安全保存 TOTP/HOTP、Steam Guard 与 Battle.net 密钥，支持二维码截图、屏幕选码、迁移包，以及 Aegis、2FAS（明文/加密）、Bitwarden、Authenticator（明文/v3 加密）和密码管理器 CSV 的导入；支持验证身份后查看设置密钥/二维码、时间校准、30 天回收站，复制后按验证码周期自动清理剪贴板；另含本地加密快照、一键恢复上一份快照与口令加密的可拷走备份。
- **稿纸计算（Calc）**：多页实时表达式、变量、常量与单位换算；在启动器输入完整算式会出现计算入口，回车把算式带入当前在用稿纸并聚焦该行（没有可用稿纸时自动新建）；稿纸内按回车把当前结果（不带千分位）带到下一行继续计算，点击结果即可复制并提示；纯数字或日期样式输入可用 `=` 前缀强制计算。
- **GitHub 星标仓库管理**：用仅存于系统钥匙串的 Personal Access Token 同步星标仓库（智能／增量／全量同步、全量周期、自动同步间隔）。工作区包含星标、标签、版本更新与设置四个页面：列表／卡片视图（「有笔记」智能视图为笔记卡片）、智能视图（有标签／有笔记／已订阅／近 30 天）、前缀搜索、多面筛选、批量操作；仓库详情含 README、笔记、Releases 与上一仓／下一仓；自定义标签支持颜色、图标、排序与仓库分配；列表与卡片视图支持右键取消星标（需 Token 具备 Starring 写权限，二次确认后调用 GitHub API 并清理本地记录与 Release 缓存）；Release 订阅在版本更新页内管理，支持未读追踪、安装包平台分组筛选。设置页包含同步、显示与版本更新三组选项。
- **翻译**：以本地离线模型为主，使用按需下载的 Hy-MT3 1.8B（约 1.3 GB，Apple 芯片在翻译设置页下载，由随包提供的 llama.cpp helper 在本机运行）。复制自然语言文字后唤起面板即可直接看到译文；输入 `translate` 进入面板内翻译页，支持多行长文本、源/目标语言选择、流式输出、交换与复制。helper 只在翻译时启动，空闲 5 分钟、关闭翻译功能或删除模型后立即退出释放内存；磁盘上的模型文件保留到用户手动删除。系统 Translation（macOS 15 及以上）保留为可选引擎。不打开第三方翻译网页、不需要 API Key 或账号；Intel Mac 在 macOS 15+ 使用系统翻译，macOS 14 上隐藏该功能并在设置页提示不可用。
- **流量监控**：第 18 个内建功能（`net` / `流量` / `traffic`）。菜单栏默认常驻上下两行实时速率，点击直接打开面板内的流量监控工作区：实时上下行速率、近 60 秒速率曲线、正在用网的 App、按时间范围（今天／昨天／近 7 天／近 30 天／开机以来／全部／自选日期）排行、近 1 小时与近 24 小时速率曲线、月报。流量按 App 归类（最外层 `.app`、命令行与系统进程），并单列「其他」与「未记录时段」。可开启新程序首次联网时的系统通知。所有统计只读取本机网卡与连接计数并写入本地 SQLite 数据库，不发起任何网络请求；系统不提供按 App 计数时降级为仅显示总速率。
- **备忘与文本片段**：支持搜索、置顶、保存状态与字数统计的纯文本备忘，以及关键词片段；只有真正复制含 `{clipboard}` 的片段时才读取剪贴板，搜索和预览不读。
- **健康提醒**：喝水与站立定时提醒、时段窗口与周末跳过、免打扰黑名单、全屏覆盖提醒与菜单栏倒计时。
- **Hosts 分段管理**：基座 + 多叠加段启用与拖拽排序、逐行临时禁用、语法与跨段冲突校验、生效预览、Diff 对比、自动备份与原子化管理员写入。
- **系统动作与系统设置面板直达**：锁屏、睡眠、关闭显示器、音量控制、媒体播放及 System Settings 子面板直达。
- **网址别名与词典**：自定义 URL 模板与系统词典查词。
- **功能详情与自定义关键词**：「设置 → 功能」支持搜索、筛选与两列卡片，全部 18 个内建功能均可进入详情查看功能说明、示例与总开关；16 个功能支持只读默认关键词与自定义关键词，应用和文件以自动匹配为主、可加快捷入口词，文本片段与快捷网址的关键词跟随各自条目。

### 中英文切换

- 内置 **跟随系统（Follow System）**、**简体中文**、**English** 三种界面语言选项。
- 在 **设置 → 通用 → 语言**（`Cmd+,`）中切换后立即生效，无需重启应用。
- 无论当前界面处于中文还是英文，搜索关键词始终同时兼容 **英文 + 中文 + 拼音**。

### 构建、测试与安装

由于 `~/Documents` 等 iCloud 同步目录会为构建产物附加 file-provider 扩展属性并导致 `codesign` 校验失败，请始终通过 `Makefile` 或显式指定 `--scratch-path "$HOME/.cache/misckit-build"` 构建：

```bash
make build                      # 编译 Debug 版本（arm64；Intel 用 ARCH=x86_64）
make test                       # 运行单元测试（swift test --arch arm64）
make scan                       # 运行敏感信息扫描自检与全仓扫描
make app CONFIG=debug           # 打包 Debug 版（app.misckit.MiscKit.dev，与正式版数据/钥匙串隔离）
make app CONFIG=release         # 打包 Release 版（~/.cache/misckit-build/product-arm64/MiscKit.app）
make install                    # 打包 Release → 干净退出旧实例 → 安装到 /Applications → 重新拉起
```

`make install` 会先验证签名与资源包、读取已安装版本号与进程 PID，门禁扫描未通过时拒绝出包。

### 数据存储

- **全局偏好设置、面板与快捷键**：`UserDefaults`。
- **各功能数据与设置**：每个功能独占 `~/Library/Application Support/MiscKit/Features/<功能id>/`（开发版为 `MiscKit-Dev/Features/<功能id>/`）。小型设置和列表使用 JSON（如 `Features/calc/sheets.json`、`Features/memo/memos.json`、`Features/githubStars/cache.json`、`Features/otp/Backups/`），大体积或检索型数据使用 SQLite（`Features/files/index.sqlite3`、`Features/networkMonitor/traffic.sqlite`）。旧目录数据在首次启动时自动迁移，旧目录保留作回退；卸载开发版时绝对不要删除正式版的 `MiscKit` 目录。
- **OTP 密钥与 GitHub Token**：仅存于 macOS 系统钥匙串；本地明文 JSON 元数据只保存条目名、备注与顺序，不含密钥。GitHub Token 使用独立服务 `app.misckit.github-stars`（按 `.dev`／`.cli` 分叉），不进入缓存、用户数据、备份、日志或错误文案。
- **普通用户内容备份**：在「设置 → 数据与权限 → 数据备份」导出备忘、片段、网址别名、稿纸以及 GitHub 用户数据（标签、别名、笔记、Release 订阅与已读），使用用户自选路径的版本化明文 JSON（上限 64 MiB，格式 v2，仍可读取 v1 文件）。恢复先校验整个文件并预览新增数量，再按 ID／关键词合并；冲突保留本机，重复恢复不会重复导入。不包含 OTP 密钥、Hosts、设置、索引、GitHub Token 与仓库／Release 缓存。
- **OTP 备份**（入口在「设置 → 功能 → OTP → 管理」，不再挂在「数据与权限」）：本地快照使用 Keychain 里的随机 32 字节密钥做 AES-256-GCM 加密，写到 `~/Library/Application Support/MiscKit/Features/otp/Backups/otp-snapshot.mkbak`，同目录临时文件 + fsync + rename 原子写入，权限 `0600`/`0700`，并保留一份 `last-good`。可拷走的导出文件使用 Argon2id（`t=3`、`m=64 MiB`、`p=1`）加 AES-256-GCM，导出/恢复前要求 Touch ID 或设备密码。备份正文含 OTP 元数据、全部密钥、备注、时间偏移与回收站；不含热键、Hosts、文件索引或界面设置。

### 安全机制与隐私

- **OTP 密钥**：通过 `SecItem*` API 严格保存在系统钥匙串中；本地 JSON 仅保存非敏感标识符与展示标签。复制的 OTP 验证码会标记为敏感/临时内容，并在验证码周期结束时自动清除（最长 60 秒，`ClipboardGuard`）。
- **Hosts 写入**：写入 `/etc/hosts` 前强制生成带时间戳的本地备份，通过系统管理员授权（`osascript`）原子写入，绝不缓存管理员凭据。
- **最小网络面**：后台仅有 Sparkle 每日一次的更新检查（访问 GitHub Releases feed，EdDSA 签名校验）。GitHub 星标仅通过 HTTPS 访问 `api.github.com`：连接时校验 Token、按偏好打开工作区自动同步或按间隔同步、手动同步、取消星标、检查 Release 更新、查看 README／Releases；Token 只发往该主机，跨主机重定向一律拒绝。本地翻译仅在用户点击翻译设置页的「下载模型」时通过 HTTPS 从 ModelScope（失败时回退 Hugging Face）下载 Hy-MT3 模型并做 SHA-256 校验；翻译在本机 helper 中完成，不向第三方发送文本。可选的系统翻译使用 Apple Translation 框架，由 macOS 下载语言包。不加载任何第三方翻译网页。流量监控不发起任何网络请求，只读取本机网卡与连接计数并写入本地数据库。当前界面不发起 AI 分析请求。不含任何分析、遥测或其他网络行为。OTP 备份不会自动上传；屏幕选码与本地字母标不离开本机。
- **权限面**：输入监控只给可选的双击修饰键唤起；屏幕录制只给「从屏幕选二维码」的一次性截屏（仅在内存识别）。不申请相机与辅助功能。完整威胁模型见 [SECURITY.md](SECURITY.md)。
- **备份威胁模型**：本地快照不能换机带走，只防误删、导入事故和本机回滚；口令加密的导出文件才是灾备路径。两者都不防已经以用户身份运行的恶意代码。
- **发布审计门禁**：打包脚本强制运行敏感信息扫描（`Scripts/scan-secrets.sh`），CI 同样覆盖。
- **漏洞披露**：如发现安全漏洞，请通过 GitHub 私密漏洞汇报通道或私下联系维护者，请勿公开发布 exploit 详情。

### 开发与贡献规范

1. **本地化（`L10n`）**：
   - 界面可见字符串统一维护于 `Sources/MiscKitCore/Resources/Localizable.xcstrings`（包含 `en` 与 `zh-Hans`），通过 `Sources/MiscKitCore/Localization/L10n.swift` 类型安全读取。
   - 启动器各工具的搜索关键词始终保持三语（中/英/拼音）兼容。
   - 视图中通过 `@Environment(\.appLanguage)` 感知语言变更，实现即时切换无需重启。
2. **设计系统与门禁测试**：
   - 统一采用 `Theme.*` 语义颜色（禁止裸用 `.red` / `.orange`、`Color.red` / `Color.orange` 或 `Theme.tertiaryText`）。
   - 字号统一走 `Type.*` 令牌；保持 `ContrastAuditTests` 与 `TypeGateTests` 测试全部通过。
3. **安全规范**：
   - 禁止提交任何真实个人路径、邮箱、域名、内部 IP 或私钥；测试用例统一使用 RFC 2606 虚拟域名（`example.test`, `example.com`）。
   - 每次提交前运行 `make scan`。

### 发布流程（维护者）

1. 先完成 `make scan`、全量 `make test`、本机 dev 构建和适用的[发布验收清单](docs/release-acceptance.md)；未经验证的工作树不得直接打 tag。
2. 同步递增 `Resources/Info.plist` 中的 `CFBundleShortVersionString` 与 `CFBundleVersion`（纯数字，严格递增）。
3. 在 `CHANGELOG.md` 顶部追加 `## [X.Y.Z]` 段落，写本次相对上一版的变化；该段落会原样成为 GitHub Release 的更新说明。首个版本写全功能，后续版本只写增量。
4. 提交后 `git tag vX.Y.Z && git push --tags`。

CI 会依次执行密钥扫描、测试、分别构建并验证双架构 DMG、校验 Sparkle EdDSA 密钥对、创建 GitHub Release 并上传 `appcast.xml`。配置 Apple 签名证书 Secrets 时，两个架构都必须使用稳定证书身份；未配置时明确回退 ad-hoc 并警告文件夹／钥匙串授权可能重新询问。两种路径都未做 Apple 公证。

### 开源许可

本项目采用 **GNU General Public License v3.0（GPL-3.0）** 开源协议，完整文本见 [LICENSE](LICENSE)。

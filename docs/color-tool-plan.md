# 「色彩」：从 uTools 颜色助手吸收什么、放弃什么

2026-12-15。来源是 `9lfmwu4tcggkcrqfo94mghjmdoi0nm0r.upxs`（uTools 5 的 UPXS 加密包）。
包里是 **颜色助手 5.0.1**（uTools 团队官方插件，456 KB，加密 + 开发者签名）。
本机 `~/Library/Application Support/uTools/plugins` 里已经装着同版本的**已解密**副本，
所以这次解包走的是那一份，没有去逆向 UPXS 的密钥。

## 一、它有什么

颜色助手 = 七个页面：

| 页面 | 内容 | 值得吸收吗 |
| --- | --- | --- |
| 颜色 | 色轮拖拽、屏幕取色、衍生色（互补/类似/三角…）、HEX/RGB/HSV/HSL 可编辑 | **部分**：衍生色与换算吸收，色轮与取色器不吸收 |
| 传统色 | 中国 384 色（故宫 24 节气 × 16）、日本 465 色，按名字搜索 | **整套吸收** |
| 渐变色 | 382 组现成渐变，点击复制 | **整套吸收** |
| UI 色卡 | Flat UI / Fluent / Open Color / Ant Design / Material 五套 | 暂缓（见下） |
| 图片色卡 | 从图片提色，还能导出成色卡图片 | 暂缓 |
| 收藏颜色 | 收藏、去重 | **吸收** |
| AI 配色 | 调 AI 接口生成配色方案 | 不吸收 |

## 二、吸收方案

**P0（demo 已做）**

1. 色值：`#RGB / #RRGGBB / #RRGGBBAA / rgb() / rgba() / hsl()` 一律能读；
   出 HEX、RGB、HSL、HSV、CMYK、LAB 六档，点一下就复制。
2. 明暗：白字/黑字对比度按 WCAG 算，直接告诉你这块色上该压哪种字。
3. 衍生色：互补（180°）、类似（+30°）、三分（+120°），点一下复制。
4. 中国传统色 384 色，按 24 节气分组；日本传统色 465 色；名字、假名、色值三路搜索。
5. 渐变 382 组，点一下复制 `linear-gradient(90deg, …)`。
6. 收藏：只存色值，重复收藏不叠。
7. 入口两条：说「色彩」进得去；把 `#3A7BD5` 直接敲进启动器，第一行就是它。

**P1（下一轮）**

- UI 色卡：五套色板的数据要另抓（体积约 40 KB）。优先 Ant Design 与 Material，
  这两套在国内项目里真会被抄。
- 屏幕取色：macOS 侧要录屏权限 + `SCContentSharingPicker`，属于新权限面，得单独过一遍权限门禁。
- 图片色卡：拖一张图进面板，k-means 提 5～8 色。导出成图片这半可以先不做。

**P2 / 不做**

- 色轮：SwiftUI 里自己画 HSV 环不划算，原生取色器已经够用。
- AI 配色：要接模型，和「离线、不联网」的现状冲突。
- 把每种格式做成可编辑输入框：复制是主要动作，回填是次要需求；先只做只读 + 复制。

## 三、demo 落在哪

- 核心：`Sources/MiscKitCore/Color/`
  - `ColorValue.swift` 色值解析与各档换算、对比度、转色相
  - `ColorPalette.swift` 色板装载与检索
  - `ColorStore.swift` 收藏
  - `Resources/ColorPalettes.json` 849 个传统色 + 382 组渐变（51 KB，脱掉原插件界面只留名字与色值）
- 界面：`Sources/MiscKit/UI/Color/ColorPane.swift`
- 接入：`ToolID.color`、`ColorTool`、`Theme` 的第四…第九块图标井（`mint`）、启动器的 `.color` 工作区
- 测试：`Tests/MiscKitCoreTests/ColorTests.swift`（9 条）

## 四、和现有设计语言的对齐

- 界面里唯一彩色的东西是色块本身；分页、按钮、检索框仍然是墨色。
- 色块上的字按色块自身亮度二选一黑白（`Theme.onSwatch`），不走语义色 —— 判断对象是数据，不是外观。
- 不新增玻璃层、不新增字号字面量，`ContrastAuditTests` / `TypeGateTests` / `LocalizationTests` 全绿。
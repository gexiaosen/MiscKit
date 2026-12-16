# 「色典」并入 MiscKit 的方案

> 2026-12-16 更名：功能名由「色彩」定为 **色典**（色之辞典，与「词典」同构；触发词保留 色彩/颜色/color）。

2026-12-15。分析对象：`~/Downloads/9lfmwu4tcggkcrqfo94mghjmdoi0nm0r.upxs`。

## 一、这是什么

**uTools 官方插件「颜色助手」5.0.1**。三条证据：

- 插件市场详情页给出的下载地址就是 `https://res.u-tools.cn/plugins/9lfmwu4tcggkcrqfo94mghjmdoi0nm0r.upxs`，
  与本机这个文件同名同源；
- UPXS 是 uTools 5 起启用的**加密 + 开发者签名**包（官方更新说明写明），整个文件熵 7.9996，没有明文段，
  密钥在 uTools 的 V8 字节码里，不适合为了取一份色板去逆向；
- 本机 `~/Library/Application Support/uTools/plugins/` 里已经装着**同版本 5.0.1 的已解密副本**
  （以插件 id 命名的 `.asar`），所以解包读的是这一份。内容与包里一致。

## 二、它有什么（逐页）

| 页面 | 实现 | 结论 |
| --- | --- | --- |
| 颜色 | 可拖色轮；屏幕取色（调 uTools 宿主 API）；衍生色 4 组（互补 / 对比 / 类似 / 中差）；HEX·RGB·HSV·HSL·CMYK 五档**可编辑**+复制 | 要，但色轮与「可编辑五档」不做 |
| 传统色 | 中国 384 色（故宫 24 节气 × 16）+ 日本 465 色，298 个名字可搜、可按相近色过滤 | **整套要**，这是它最值钱的部分 |
| 渐变色 | 382 组现成渐变，点击复制 | **整套要** |
| 收藏颜色 | 存在 uTools 内置 db | 要，改成 MiscKit 自己的 UserDefaults |
| UI 色卡 | Flat UI / Fluent / Open Color / Ant Design / Material 五套 | 二期 |
| 图片色卡 | ColorThief 那套中位切分量化，提色后还能画成色卡图导出 | 二期 |
| AI 配色 | 走 uTools 的 AI 能力 | 不做 |

## 三、方案

### P0 — 已经跑通（`feat/color` 分支）

- **色值**：`#RGB / #RRGGBB / #RRGGBBAA / rgb() / rgba() / hsl()` 都能读；
  出 HEX、RGB、HSL、HSV、CMYK、LAB 六档，点一下复制。比原插件多一档 LAB，少一个可编辑输入框。
- **明暗**：按 WCAG 算白字/黑字对比度，直接给结论 —— 原插件没有这条，是纯增项。
- **衍生**：互补（180°）、类似（+30°）、三分（+120°），点一下复制。
- **节气**：二十四节气做索引（四季各一行、行内六个，一屏排完不滚动），右侧是当前节气的十六色；
  默认落在今天所在的节气，只装原书那 384 色。
- **传统色**：不在二十四节气里的那套中国古典色（乳白、杏仁黄、朱红……）526 色，平铺成整页。
- **日本色**：465 色平铺成整页，名字全部转成简体中文。
  （以上三页都支持名字/颜色/色值搜索，一输入就切到该页全库结果。）
- **渐变**：382 组，复制 `linear-gradient(90deg, …)`。
- **收藏**：只存色值，去重。
- **入口两条**：关键词「色彩」；或把 `#3A7BD5` 直接敲进启动器，第一行就是它 —— 取到色值的人不会先去想词。

数据的来路：`Resources/ColorPalettes.json`（51 KB），从插件的三个内嵌 JSON 里抽出来，剥掉界面只留名字与色值。

### P1 — 二期，各一项

1. **屏幕取色**：macOS 有 `NSColorSampler`（系统放大镜），**不需要录屏权限**，一个按钮 + 一次回调。
   这是我原先估高的一项，实际成本不到一天。
2. **UI 色卡**：五套色板要另抓一份数据（约 40 KB）。优先 Ant Design 与 Material，国内项目抄这两套最多。
3. **图片色卡**：拖图进面板 → 中位切分提 5~8 色。算法照 ColorThief，不用引入依赖。

### 不做

- **色轮**：SwiftUI 手画 HSV 环不划算，系统取色器已经覆盖这个需求。
- **AI 配色**：要联网、要 key，和 MiscKit「离线优先」的现状冲突。
- **五档可编辑**：复制是主路径，回填是长尾；先只读 + 复制。
- **色卡图导出**：等有人真的要把色板发给别人再说。

## 四、和 MiscKit 的贴合

- 走**面板内工作区**（和稿纸同一层），不另开窗口 —— 取色是"顺手一下"，不该切应用。
- 界面里唯一彩色的是色块本身；分页、检索框、按钮仍是墨色。
- 色块上的字按色块自身亮度二选一黑白（`Theme.onSwatch`），判断对象是数据，不是外观。
- 不新增玻璃层、不新增字号字面量；`ContrastAuditTests` / `TypeGateTests` / `LocalizationTests` 全绿。

## 五、代码落点

```
Sources/MiscKitCore/Color/ColorValue.swift    解析、六档换算、对比度、转色相
Sources/MiscKitCore/Color/ColorPalette.swift  色板装载与检索
Sources/MiscKitCore/Color/ColorStore.swift    收藏
Sources/MiscKitCore/Color/SolarTerms.swift    二十四节气表与"今天落在哪个节气"
Sources/MiscKitCore/Resources/ColorPalettes.json
Sources/MiscKitCore/Tools/ColorTool.swift     两条入口
Sources/MiscKit/UI/Color/ColorPane.swift      四页工作区
Tests/MiscKitCoreTests/ColorTests.swift       11 条
```
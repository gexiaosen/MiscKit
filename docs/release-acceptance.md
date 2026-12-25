# 发布与实景验收清单

本清单用于每次正式发版。未实际执行的项目保持未勾选；单元测试、编译和 CI 不能替代低版本系统、Intel、VoiceOver 或真实壁纸下的人工验收。

## 1. 本地自动门禁

在本机待发布提交上执行，全部通过后才能进入发版：

```bash
make scan
make test
make app CONFIG=debug
```

- [ ] 敏感信息扫描自检与全仓扫描通过。
- [ ] 全量 Swift Testing 通过；不能只跑定向测试。
- [ ] 本机 dev 包版本带 `a/b/c` 后缀，使用独立 bundle ID 与 `MiscKit-Dev` 数据目录。
- [ ] 验证只使用 `~/.cache/misckit-build/product-arm64` 下的 dev 产物，不碰 `/Applications` 生产包。
- [ ] `git diff --check` 通过，工作树改动范围已经核对。

## 2. 发布链与签名

- [ ] 本地完整验证通过后才提交、打 tag、推送；不在生产环境边构建边修。
- [ ] `vX.Y.Z`、`CFBundleShortVersionString` 一致，`CFBundleVersion` 为严格递增的纯数字。
- [ ] `CHANGELOG.md` 对应版本段落就是本次 Release 说明。
- [ ] CI 分别构建并验证 `arm64` 与 `x86_64`，不生成 universal 单包。
- [ ] `SPARKLE_PRIVATE_ED_KEY` 与 `SUPublicEDKey` 配对校验通过；EdDSA 私钥只存在 GitHub Secrets。
- [ ] 配置 `MISCKIT_SIGNING_CERT_P12` 与 `MISCKIT_SIGNING_CERT_PASSWORD` 时，两个架构的 designated requirement 均含 `anchor apple generic`。
- [ ] 未配置 Apple 证书时，明确接受 ad-hoc 回退及其后果：重装／升级后文件夹权限与钥匙串授权可能重新询问。EdDSA 更新签名仍必须通过。
- [ ] 未做 Apple 公证时，下载页保留首次打开的 Gatekeeper 说明。

## 3. 系统与视觉实景矩阵

每个目标系统至少覆盖浅色／深色、明亮／深色／高反差壁纸各一组。

- [ ] macOS 14 + Intel：启动、唤起、文件搜索、OTP 复制、Hosts 授权写入、设置页与更新检查。
- [ ] macOS 14/15 回退材质：面板边缘、选中行、小字对比度、窗口圆角与阴影正常。
- [ ] macOS 26+ Liquid Glass：单层底衬，无叠层泛白；默认玻璃下正文与辅助文字清晰可读。
- [ ] Apple Silicon 当前系统：完整主流程与设置页所有页签。
- [ ] 中英文、长标题、长副标题、四位以上数字和中英混排无截断、重叠或跳动。
- [ ] 开启「减少透明度」后面板使用不透明底，文字对比度不下降。
- [ ] 开启「减少动态效果」后无硬编码残留动画；关闭后动效时长遵循设置倍率。
- [ ] VoiceOver：结果行按“标题／副标题／来源／快捷键”阅读，没有重复念装饰元素；所有按钮有可理解标签。
- [ ] 键盘完整走通：上下选择、回车执行、⌘ 数字、Esc 退出工作区／收起面板，焦点不丢失。

## 4. 功能与数据安全

- [ ] 文本片段搜索和预览不读取剪贴板；只有实际复制 `{clipboard}` 片段时读取。
- [ ] 备忘、片段、网址别名保存失败时显示错误，草稿与本机内容不丢。
- [ ] 关闭应用／文件功能后，匹配、入口、扫描和目录观察都停止；重新开启可恢复。
- [ ] 普通内容导出包含备忘、片段、网址别名、稿纸，不包含 OTP、Hosts、设置和索引。
- [ ] 普通内容恢复先展示新增数量；同 ID／同关键词保留本机，第二次恢复不重复。
- [ ] 非法格式、未来版本、非法 URL、重复关键词、空内容和超过 64 MiB 的文件均被拒绝。
- [ ] 恢复中途失败可重试；界面不报告假成功。
- [ ] OTP 导出／恢复仍走独立加密与身份验证流程，密钥不出现在普通 JSON 备份中。

## 5. 性能基线

固定同一台机器、同一份脱敏快照和同一电源状态，再比较修改前后；阶段中位数不设跨机器通用硬阈值。

```bash
MISCKIT_BENCH_DB="$HOME/.cache/misckit-bench/snapshot.sqlite3" \
  swift test --filter 'FileIndexPhaseTimingTests|FileSearchColdStartTests'
```

- [ ] 六条代表查询分别记录 fast/body/count 中位耗时，与同机基线比较。
- [ ] 冷启动与正式 folders/modified 配置守住测试中的 500ms 首条门禁；预热场景不超过 1200ms。
- [ ] 连续键入只展示最后一个 generation 的 body，不被旧查询覆盖。
- [ ] 面板 `summon → visible` 沿用 100ms 目标，用 `make hotkey-log` 复核。
- [ ] 隐藏面板不保留提示词 10Hz 轮询；关闭索引后无持续扫描任务。

## 6. 验收记录

| 日期 | 版本 / 提交 | 机器与系统 | 自动门禁 | 实景矩阵 | 性能基线 | 结论 |
|---|---|---|---|---|---|---|
| 待填写 | 待填写 | 待填写 | 待执行 | 待执行 | 待执行 | 不得据此发布 |

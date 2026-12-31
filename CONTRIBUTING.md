# 参与 ClipLite

欢迎提交问题、改进文档或发起 Pull Request。中文和英文都可以。涉及隐私泄露的报告请走[私密渠道](SECURITY.md)，不要附上真实剪贴板记录。

## 开始前

- 在 [Issues](https://github.com/bajiyikouchengzi/ClipLite/issues) 中搜索相似问题。新功能请先描述使用场景，尤其是需要新增权限、网络访问或常驻任务的改动。
- 使用 macOS 14 或更高版本，安装 Xcode 或 Command Line Tools。在自己的 Fork 上创建分支，进入仓库根目录。
- 无需手动安装依赖或创建 Xcode 工程。首次运行会从 Sparkle 官方仓库下载固定版本框架并校验 SHA-256，缓存位于 `build/`。脚本使用 `swiftc` 的 Swift 5 语言模式，编译当前架构。

```sh
git switch -c fix/category-navigation
./build.sh
./test.sh
```

`./build.sh` 生成本机签名的应用，不会自动安装。**手动启动开发版会使用和已安装版本相同的本地数据目录**；不要同时运行两个版本。涉及迁移或删除的测试请用临时目录。

## 从哪里读代码

| 模块 | 入口 |
| --- | --- |
| 菜单栏、剪贴板监听、键盘事件 | [App.swift](Sources/App.swift)、[Hotkey.swift](Sources/Hotkey.swift) |
| 历史、容量与查询 | [History.swift](Sources/History.swift)、[Search.swift](Sources/Search.swift)、[Model.swift](Sources/Model.swift) |
| 归档、加密与片段 | [Archive.swift](Sources/Archive.swift)、[Snippets.swift](Sources/Snippets.swift) |
| 面板、滚动与设置 | [Panel.swift](Sources/Panel.swift)、[SlimScroller.swift](Sources/SlimScroller.swift)、[Preferences.swift](Sources/Preferences.swift) |
| 快捷操作和内容处理 | [Actions.swift](Sources/Actions.swift)、[TextTools.swift](Sources/TextTools.swift)、[Media.swift](Sources/Media.swift) |

## 如何验证

在已登录桌面的 macOS 会话中运行 `./test.sh`。测试创建屏幕外窗口，使用独立命名剪贴板、合成图、临时存档和临时密钥，不向前台应用发送按键。请保持这些隔离措施。

- [EfficiencyTests.swift](Tests/EfficiencyTests.swift)：拆分粘贴、文件导出、模板、OCR 搜索、筛选和历史容量。
- [WorkflowTests.swift](Tests/WorkflowTests.swift)：撤销、清理、链接净化、粘贴队列及剪贴板变化保护。
- [AccessibilityGuideTests.swift](Tests/AccessibilityGuideTests.swift)：模拟授权、拖放数据和定时器退出。
- [Smoke.swift](Tests/Smoke.swift)：键盘、输入法、剪贴板往返、OCR 和界面渲染。
- [Upgrade.swift](Tests/Upgrade.swift)：旧存档迁移、加密、片段、筛选与转换。
- [Stability.swift](Tests/Stability.swift)：历史容量、搜索取消、连续写入和滚动交互。

更新界面时可从 `build/1.4.4/` 挑选测试生成的截图更新 `docs/images/`。检查深色与浅色、空列表、中文输入法和键盘操作。不要把真实桌面或历史截图提交到仓库。

### 大容量回归

- [StorageTests.swift](Tests/StorageTests.swift) 随 `./test.sh` 运行，验证内联记录迁移、原件按需读取、索引更新、加密切换和分页。
- 在已登录的桌面运行 `./stress.sh`，或指定若干场景，例如 `./stress.sh BOSS_100K BURST_50MS`。默认不包含 24 小时测试。用 `CLIPLITE_STRESS_ROUNDS=5 ./stress.sh MILLION EXTREME_LIMIT` 测 5 轮不同编号查询，每轮 20 次。两组还会启动第二个进程重开临时库，单独统计从读取到生成首屏的耗时与内存。压测会生成大量合成数据，建议至少预留 3 GiB 临时磁盘空间。[场景与口径](docs/performance-1.4.0.md)

### 长时间稳定性测试

在已登录桌面的 Mac 上运行 `./soak.sh 180`（秒数可改为 86400 或 259200 进行 24 / 72 小时测试）。使用独立命名剪贴板、模拟文本和图片、屏幕外面板，循环执行搜索、切换、淘汰和缓存回收。每 30 秒输出运行秒数、轮数、条数、原始内容字节、进程内存足迹字节和线程数。测试检查计数与容量，在超过 62 秒时校验敏感记录实际定时过期。长测观察稳定阶段的趋势，不要将持续施压时的资源占用当作空闲数据。

### 搜索性能

```sh
mkdir -p build
swiftc -O Sources/{History,Payload,Archive,Search}.swift Tests/SearchPerformance.swift -o build/Bench
./build/Bench
```

基准使用 500 和 2,000 条合成文本，统计首次拼音、缓存拼音和中文查询的中位耗时，不计输入等待和渲染。对比时请注明芯片、macOS 版本、Swift 版本，并在同一机器上运行修改前后的代码。

### 本机打包

```sh
./build.sh
./package.sh
(cd build/1.4.4 && shasum -a 256 -c SHA256SUMS)
```

本机临时签名不等于 Developer ID 签名。另见 [1.0 验收记录](RELEASE-1.0.md)。

### 维护者发布正式版

修改 `Support/Info.plist` 的短版本号并严格递增 `CFBundleVersion`。更新判断依据为构建号。普通贡献者无需也不应访问更新私钥。

```sh
./build.sh --universal
./test.sh
./package.sh
./Support/sign-release.sh
```

最后一步仅供维护者执行，要求本机钥匙串中的 Sparkle 账号 `local.cliplite.ClipLite.updates` 与应用内的公钥匹配。妥善备份钥匙串签名密钥；不要导出到仓库、日志或发布附件。工具会校验通用 ZIP，签署 ZIP 和更新源并重新生成校验和。

在对应的 `v<短版本号>` GitHub Release 草稿中同时上传通用 DMG、ZIP、`appcast.xml` 和 `SHA256SUMS`，确认远端摘要后再发布为 Latest。发布后核对最新更新源、安装包签名及检查更新结果。不要手动修改已签名文件或替换已发布的同版本构建。Fork 发行自己的版本时，请更换包标识、更新源、发布路径和签名密钥。

## 提交检查

1. 一个 PR 集中解决一个问题。保持 Swift 四空格缩进，在关键边界条件处补充简短中文注释。
2. 修复问题时附复现步骤，尽量增加回归测试。说明实际执行的命令，以及尚未验证的部分。
3. 运行 `git diff --check`，检查暂存区。排除本机构建、数据库、导出片段、凭据和个人信息。
4. 如果行为、快捷键、设置或数据格式改变，同步更新[使用手册](docs/guide.md)。提交的内容应可按项目的 [MIT 许可证](LICENSE) 分发。

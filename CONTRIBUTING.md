# 参与 ClipLite

欢迎提交问题、改进文档或发起 Pull Request。中文和英文都可以。涉及隐私泄露的报告请走[私密渠道](SECURITY.md)，不要附上真实剪贴板记录。

## 开始前

- 在 [Issues](https://github.com/bajiyikouchengzi/ClipLite/issues) 中搜索相似问题。新功能请先描述使用场景，尤其是需要新增权限、网络访问或常驻任务的改动。
- 使用 macOS 14 或更高版本，安装 Xcode 或 Command Line Tools。在自己的 Fork 上创建分支，进入仓库根目录。
- 无需安装第三方包或创建 Xcode 工程。脚本使用 `swiftc` 的 Swift 5 语言模式，编译当前架构。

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

- [Smoke.swift](Tests/Smoke.swift)：键盘、输入法、剪贴板往返、OCR 和界面渲染。
- [Upgrade.swift](Tests/Upgrade.swift)：旧存档迁移、加密、片段、筛选与转换。
- [Stability.swift](Tests/Stability.swift)：历史容量、搜索取消、连续写入和滚动交互。

更新界面时可从 `build/1.0.0/` 挑选测试生成的截图更新 `docs/images/`。检查深色与浅色、空列表、中文输入法和键盘操作。不要把真实桌面或历史截图提交到仓库。

### 搜索性能

```sh
mkdir -p build
swiftc -O Sources/History.swift Sources/Search.swift Tests/SearchPerformance.swift -o build/Bench
./build/Bench
```

基准使用 500 和 2,000 条合成文本，统计首次拼音、缓存拼音和中文查询的中位耗时，不计输入等待和渲染。对比时请注明芯片、macOS 版本、Swift 版本，并在同一机器上运行修改前后的代码。

### 本机打包

```sh
./build.sh
./package.sh
(cd build/1.0.0 && shasum -a 256 -c SHA256SUMS)
```

本机临时签名不等于正式分发签名。公开分发前的检查项见 [1.0 验收记录](RELEASE-1.0.md)。

## 提交检查

1. 一个 PR 集中解决一个问题。保持 Swift 四空格缩进，在关键边界条件处补充简短中文注释。
2. 修复问题时附复现步骤，尽量增加回归测试。说明实际执行的命令，以及尚未验证的部分。
3. 运行 `git diff --check`，检查暂存区。排除本机构建、数据库、导出片段、凭据和个人信息。
4. 如果行为、快捷键、设置或数据格式改变，同步更新[使用手册](docs/guide.md)。提交的内容应可按项目的 [MIT 许可证](LICENSE) 分发。

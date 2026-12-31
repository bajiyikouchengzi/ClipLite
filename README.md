<p align="center">
  <img src="docs/images/icon.png" width="100" alt="ClipLite 图标">
</p>

<h1 align="center">ClipLite</h1>

<p align="center">
  <strong>按下 ⌥ V，找回刚才复制过的内容。</strong><br>
  轻量的 macOS 原生剪贴板管理器，支持中文搜索、拼音搜索和键盘操作。
</p>

<p align="center">
  <a href="https://github.com/bajiyikouchengzi/ClipLite/actions/workflows/ci.yml"><img src="https://github.com/bajiyikouchengzi/ClipLite/actions/workflows/ci.yml/badge.svg?branch=main" alt="macOS 构建与测试"></a>
  <img src="https://img.shields.io/badge/macOS-14%2B-333333" alt="macOS 14 及以上">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-16855B" alt="MIT 许可证"></a>
</p>

<p align="center">
  <a href="https://github.com/bajiyikouchengzi/ClipLite/releases/latest">下载最新版</a> · 简体中文 · <a href="README.en.md">English</a> · <a href="#轻量常驻快速搜索">性能实测</a> · <a href="docs/guide.md">使用手册</a> · <a href="CONTRIBUTING.md">参与贡献</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/dark-json.png">
    <img src="docs/images/light-json.png" width="916" alt="ClipLite 历史列表，右侧预览格式化后的 JSON">
  </picture>
</p>

刚复制的链接被下一次复制覆盖了？按 **⌥ V**，输入 `app:Safari url:`，选中链接后按回车，再到目标位置按 **⌘ V**。如果只记得中文读音，输入 `jtb` 也能搜到「剪贴板」。

ClipLite 常驻菜单栏，使用 SwiftUI 和 AppKit 构建。无需注册账号，搜索和图片文字识别都在本机完成。**默认只在内存中保留历史，退出即清空。**

## 1.4.4 · macOS 27 自动粘贴授权

在「设置 → 通用」查看授权范围和当前应用的粘贴方式。macOS 27.3 起可只授权常用应用。点击请求后没弹窗？在「系统与 App 保护覆盖」中点 **＋ → 最近请求 → ClipLite**。详见[自动粘贴授权步骤](docs/guide.md#自动粘贴授权)。

## 1.4.1 · 修复重启后历史丢失

开启「退出后保留历史」后，重启时会正确读取明文和加密存档。**如果 1.4.0 已退出，请勿重新打开旧版**，先备份历史目录，再直接[覆盖安装](#下载安装)。本次修复不会找回已删除的记录。

## 1.4.0 · 大容量历史

- 默认仅内存，2,000 条或 96 MiB。单条纯文本支持 50 MiB，长文本按段预览。历史条数最高可选 100 万条，容量最高 8 GiB，先达到的限制生效。
- 开启「退出后保留历史」后，原图与超过 64 KiB 的文本独立存入 SQLite，列表每次加载 256 条。明文库使用 FTS5 辅助部分字面查询；加密库不建明文索引。
- 构建 18 实测：新进程从已有明文库恢复 100 万条短文本并生成首批结果约 0.94 秒，不含应用启动或旧库迁移。
- [1.4.0 压测结果](docs/performance-1.4.0.md) · [升级说明](docs/guide.md#安装与升级)。旧版仍在运行且需要保留历史时，请先开启「退出后保留历史」，再退出并备份历史目录。

## 轻量常驻，快速搜索

空历史后台内存中位数 **27.3 MiB**，平均 CPU **0.043%**。混合组包含 10 万条短文本、1 条 50 MiB 文本、1,000 张 1080p 图片和 1,000 条文件引用。

| 明文持久化测试 | 100 万条短文本 | 混合组 |
| --- | ---: | ---: |
| 新进程读库到首批结果 | 940.79 ms | 110.55 ms |
| 新进程恢复后内存 | 195.2 MiB | 72.9 MiB |
| 八位数字单命中搜索 P95（五轮范围） | 15.20–18.57 ms | 13.54–15.52 ms |

> ClipLite 1.4.0 · Apple M4 · 32 GB · macOS 27.2。隔离测试，不含应用启动、首次迁移或最终绘制。拼音、短词与加密历史的检索耗时可能更高。[完整测试报告](docs/performance-1.4.0.md)

## 下载安装

**[下载 ClipLite 1.4.4 · DMG](https://github.com/bajiyikouchengzi/ClipLite/releases/download/v1.4.4/ClipLite-1.4.4-universal.dmg)** · [ZIP 和 SHA-256 校验值](https://github.com/bajiyikouchengzi/ClipLite/releases/tag/v1.4.4) · macOS 14+ · Apple Silicon 与 Intel 通用

1. 打开 DMG，将 ClipLite 拖入「应用程序」，推出磁盘镜像，从「应用程序」启动。
2. 当前为本机临时签名，未使用 Developer ID，也未经 Apple 公证。若首次启动提示无法验证开发者，请先确认来源并核对 SHA-256。信任该版本后，可按 [Apple 说明](https://support.apple.com/zh-cn/102445)在「系统设置 → 隐私与安全性」选择「仍要打开」。受管设备可能没有此选项。若系统提示包含恶意软件、文件损坏或校验不符，请停止安装。
3. 按 **⌥ V** 呼出面板。默认回车只复制，到目标应用按 **⌘ V** 粘贴。

### 检查更新

从菜单栏或「设置」底部选择 **检查更新…**。发现新版本后，确认下载并选择安装和重启。安装前请保存草稿和需要保留的历史；仅在内存中的记录会随重启清空。没有更新入口的旧版需手动安装一次。

更新使用 [Sparkle](https://sparkle-project.org/)，默认不在后台检查。主动检查时会连接 GitHub 获取签名更新源，确认更新后下载 ZIP，先验签再解压。不会发送剪贴板或片段内容。详见[更新与校验](docs/guide.md#更新与校验)。

## 1.3.0 新功能

- 一行表格拆成粘贴队列，预览、调序、跳过或回退，再用 **⌃ ⌥ V** 逐项填表。
- 用 **⌘ F** 按日期、应用、标签和收藏筛选。识别截图后，用 `img: ysbg` 就能找回「验收报告」。
- 用 **⌘ K** 将文本或图片生成文件、复制多条文件名，或复制模板。片段编辑器可预览变量展开结果。
- 图片较多可把默认的 **48 MiB** 提高到 **96 / 192 / 384 MiB**。超容量时优先移除旧的非收藏图片。[图片与性能测试](docs/performance-1.3.0.md)

[更新日志](CHANGELOG.md) · [使用手册](docs/guide.md)

## 1.2.0 新功能

- 搜索时保留上一屏列表，新结果就绪后再切换。连续复制时，收录中位耗时从 **233 ms 降至 53.2 ms**，空闲后恢复低频检查。[查看更新日志](CHANGELOG.md)
- 新识别出的敏感文本默认遮罩，仅在内存中保留 5 分钟。在预览栏按住 **⌥** 临时查看，也可选择直接跳过。[查看保护范围](docs/guide.md#敏感文本保护120)
- 在「设置 → 存储」查看各类历史和本地文件的占用，或释放图片和搜索缓存。

## 窗口大小

拖动面板边缘或右下角调整整窗大小，松手后自动记住尺寸。也可以在「设置 → 窗口」用无刻度滑块调节宽高。按 **⌘ 0** 恢复默认大小，不改变呼出位置和其他偏好。[查看窗口设置说明](docs/guide.md#窗口大小)

## 粘贴与历史管理

- **顺序粘贴**：按 ⌘ J 依次选中多条文本或链接，按 ⌘ ⇧ J 启动，再按 ⌃ ⌥ V 逐条粘贴。
- **纯文本与链接**：在「通用」中启用全局纯文本粘贴，或在 ⌘ K 中选择「净化链接」并预览结果。
- **历史管理**：普通单条删除可在 5 秒内撤销。按类型、日期清理时默认保留收藏。
- **使用引导**：提供首次启动介绍和[自动粘贴授权引导](docs/guide.md#自动粘贴授权)。未授权时仍可复制并手动粘贴。

## 从源码运行

需要 macOS 14 或更高版本，以及 Xcode 或 Command Line Tools。没有安装开发工具时，先运行 `xcode-select --install`，等待安装完成。

```sh
git clone https://github.com/bajiyikouchengzi/ClipLite.git
cd ClipLite
./build.sh
open build/1.4.4/ClipLite.app
```

启动后，在菜单栏找到双层折角纸张图标。试着间隔一秒复制两段不同的文字，按 **⌥ V**，用 **↓** 选中第一段，按 **回车** 把它放回剪贴板。

- **想改快捷键？** 按 **⌘ ,** 打开「通用」，点击「全局呼出快捷键」重新录制。
- **想直接粘贴？** 开启「回车自动粘贴」，并根据[系统版本授权](docs/guide.md#自动粘贴授权)。macOS 27.3 起支持按目标应用授权。默认只复制，无需该权限。
- **准备长期使用？** 退出后将生成的应用移到「应用程序」再启动。旧版用户请先看[升级说明](docs/guide.md#安装与升级)。

> 首次构建会下载并校验固定版本的 Sparkle。默认编译当前架构，通用版使用 `./build.sh --universal`。

## 常用操作

| 想做什么 | 怎么操作 |
| --- | --- |
| 找回今天复制的链接 | 输入 `today: app:Safari url:`，可继续追加关键词 |
| 从截图中提取文字 | 选中图片 → **⌘ K** →「识别图片文字 · OCR」。识别后可以按图片里的文字搜索 |
| 复用日报模板 | **⌘ N** 新建片段，写入 `{{date}} · 今日进展`，每次使用时自动填入日期 |
| 合并几条记录 | 按 **⌘ J** 依次标记，回车合并文本或纵向拼接图片 |
| 整理代码和数据 | 选中文本按 **⌘ K**，搜索 JSON 格式化、去重、Base64 或 URL 编解码 |

<p align="center">
  <img src="docs/images/light-snippets.png" width="48%" alt="按分组和标签整理常用片段">
  <img src="docs/images/dark-actions.png" width="48%" alt="深色模式下的图片快捷操作">
</p>

## 键盘速查

| 快捷键 | 操作 |
| --- | --- |
| **⌥ V** | 呼出或隐藏面板 |
| **⌘ 0** | 恢复默认窗口大小（590 × 466 pt，不含预览栏） |
| **← / →** · **⌘ [ / ⌘ ]** | 空搜索框时左右切换分类；已有关键词时用后一组 |
| **↑ / ↓** · **回车** | 选择记录并使用；也可用 **⌘ 1** 至 **⌘ 9** 直接选取 |
| **空格** · **⌥ 空格** | 开关预览；搜索时用 **⌥ 空格** |
| **⌘ D** · **⌘ E** | 收藏或取消收藏 · 编辑内容 |
| **⌘ K** · **Esc** | 查看当前可用操作 · 返回上一级 |

更多用法见[完整快捷键表](docs/guide.md#键盘操作)、[搜索语法与图片工具](docs/guide.md#搜索图片与开发者操作)和[片段模板](docs/guide.md#片段)。

## 数据保存在什么地方？

| 内容 | 默认行为 | 可选设置 |
| --- | --- | --- |
| 剪贴板历史 | 仅内存，默认 2,000 条，原始数据合计默认上限 96 MiB | 「隐私」中开启退出后保留，使用本地 SQLite；「存储」中可另开 AES-GCM 加密 |
| 手动保存的片段 | 本地明文 JSON，退出后保留 | 独立导入、导出和删除，不随历史清理或加密 |
| 复制的文件 | 只保存文件引用 | 原文件移走后，引用可能失效 |

复制密码或令牌前，建议从菜单栏暂停记录。忽略应用和敏感文本过滤只影响新记录，且可能漏判。[查看存储路径、加密范围与清理规则](docs/guide.md#存储与隐私)。

## 开发与反馈

```sh
./test.sh       # 回归、稳定性、OCR 和界面测试
./package.sh    # 先运行 ./build.sh，再生成本机 ZIP、DMG 和校验和
```

- [贡献指南](CONTRIBUTING.md)：源码结构、测试方法、搜索基准和提交规范。
- [1.0 本地验收记录](RELEASE-1.0.md)：已测场景、性能对比及仍需实机验证的项目。
- [报告问题或建议功能](https://github.com/bajiyikouchengzi/ClipLite/issues/new/choose)。涉及隐私泄露或安全问题，请[私下报告](SECURITY.md)。

## 许可证

[MIT](LICENSE) © 2026 ClipLite contributors

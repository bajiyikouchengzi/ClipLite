<p align="center">
  <img src="docs/images/icon.png" width="100" alt="ClipLite icon">
</p>

<h1 align="center">ClipLite</h1>

<p align="center">
  <strong>Press ⌥ V to find what you copied earlier.</strong><br>
  A lightweight native macOS clipboard manager with fast Pinyin search and on-device OCR.
</p>

<p align="center">
  <a href="README.md">简体中文</a> · English · <a href="#small-footprint-fast-search">Benchmarks</a> · <a href="LICENSE">MIT</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/dark-json.png">
    <img src="docs/images/light-json.png" width="916" alt="Clipboard history and a formatted JSON preview">
  </picture>
</p>

ClipLite uses SwiftUI and AppKit. Clipboard history, search and OCR work offline without an account. The app interface is currently in Simplified Chinese.

## Small footprint, fast search

The universal DMG is just **4.18 MB**. Over two minutes in the background after a restart, ClipLite used about **45 MiB** of memory (median) and averaged **0.06% CPU**.

With 500 entries (the default limit), results for “窗口” (window) were ready about **47 ms** after typing stopped.

| Median search time | 500 entries | 2,000 entries |
| --- | ---: | ---: |
| Chinese text: 窗口 | **47.3 ms** | 51.7 ms |
| Pinyin: `jiantie` (already indexed) | **47.9 ms** | 54.0 ms |
| First Pinyin search: `jtb` (includes indexing) | 95.9 ms | 125.0 ms |

> ClipLite 1.1.1 · Apple M4 · 32 GB · macOS 27.2. Background measurements used the installed app. Search tests used short synthetic texts and included the 45 ms input delay, but not screen rendering. Memory use varies with clipboard contents and time since launch. [Full benchmark report (中文)](docs/performance-1.1.1.md)

## Download and update

[Download the universal DMG](https://github.com/bajiyikouchengzi/ClipLite/releases/download/v1.1.1/ClipLite-1.1.1-universal.dmg) · [ZIP and SHA-256 checksums](https://github.com/bajiyikouchengzi/ClipLite/releases/tag/v1.1.1) · macOS 14+, Apple Silicon and Intel.

Drag ClipLite into Applications, eject the disk image and open the installed app. This release is ad hoc signed, **not Developer ID signed or notarized**. For an unidentified-developer alert, first verify the source and checksum. If you trust the file, follow [Apple’s instructions](https://support.apple.com/en-us/102445) for **Privacy & Security → Open Anyway**. Managed Macs may restrict this. Do not proceed if the checksum differs or macOS reports damage or malware.

Choose **检查更新…** (Check for Updates) in the menu bar or settings. [Sparkle](https://sparkle-project.org/) checks GitHub on request and verifies the signed feed and archive before installation. No clipboard content is sent. Save drafts and any in-memory history you need before restarting. Older builds without the updater require a one-time manual installation.

## What’s new in 1.1.1

Drag a panel edge or the bottom-right corner to resize. The app remembers your dimensions when you release the mouse. You can also adjust the width and height in **设置 → 窗口**. Press **⌘ 0** to restore 590 × 466 pt without changing your other preferences. The preview adds 326 pt to the width.

## Build and run

Use macOS 14 or later with Xcode or its Command Line Tools (`xcode-select --install`). The script builds for your current architecture and signs locally. The first build downloads and verifies a pinned Sparkle release. Use `./build.sh --universal` to build both architectures.

```sh
git clone https://github.com/bajiyikouchengzi/ClipLite.git
cd ClipLite
./build.sh
open build/1.1.1/ClipLite.app
```

Copy two different pieces of text a second apart. Press **⌥ V**, select the older one with **↓**, then press **Return**. Paste it with **⌘ V**. To change the hotkey, open settings with **⌘ ,**. Automatic paste is optional and requires macOS Accessibility permission.

## Try it

- **Search:** type `today: app:Safari url:` to find links copied from Safari today, or `jtb` to match 剪贴板 by its Pinyin initials.
- **Navigate:** use **← / →** to switch categories when the search field is empty, or **⌘ [ / ⌘ ]** to keep your query. Press **⌥ Space** to toggle the preview.
- **Transform:** press **⌘ K** on an image to extract text or scan a QR code. On text, format JSON, remove duplicate lines or generate a QR code.
- **Sequential paste:** mark text or links with **⌘ J**, start the queue with **⌘ ⇧ J**, then press **⌃ ⌥ V** once per entry.
- **Combine:** mark entries with **⌘ J**, then press **Return** to join text or stack images in selection order.
- **Reuse:** press **⌘ N** to create a snippet. Templates support `{{date}}`, `{{time}}`, `{{uuid}}` and `{{clipboard}}`.

## Privacy

History stays in memory by default (500 entries, up to 48 MiB of payload). Quitting clears it. Optional local SQLite storage and per-entry AES-GCM encryption are separate settings. The key is stored in the Mac’s Keychain. **Snippets and exports are plaintext**, even with history encryption enabled. Pause capture from the menu bar before copying secrets.

## Development

Run `./test.sh` in a macOS desktop session. Tests use a separate pasteboard, generated images and temporary storage. After building, run `./package.sh` to create local ZIP and DMG files with SHA-256 checksums.

[User guide (中文)](docs/guide.md) · [Contributing (中文)](CONTRIBUTING.md) · [Issues](https://github.com/bajiyikouchengzi/ClipLite/issues/new/choose) · [Report a security issue privately](SECURITY.md)

[MIT License](LICENSE) © 2026 ClipLite contributors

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

The universal DMG is **4.52 MB**. Splitting a spreadsheet row into 100 tab-separated fields and building a paste queue took a median of **0.38 ms**. After running OCR on a screenshot, you can find it again using Pinyin initials.

| Median search time | 500 entries | 2,000 entries |
| --- | ---: | ---: |
| Chinese text: 窗口 | **14.6 ms** | 24.4 ms |
| Pinyin: `jiantie` (already indexed) | **17.0 ms** | 26.5 ms |

> ClipLite 1.3.0 · Apple M4 · 32 GB · macOS 27.2. In isolated tests, the app averaged **0.03% CPU** at idle with an empty history. Memory footprint was about **40 MiB** after searching 500 short entries and hiding the panel. Search includes input delay but not rendering. Queue timing excludes pasting into other apps. [Full benchmark report (中文)](docs/performance-1.3.0.md)

## Download and update

[Download the universal DMG](https://github.com/bajiyikouchengzi/ClipLite/releases/download/v1.3.0/ClipLite-1.3.0-universal.dmg) · [ZIP and SHA-256 checksums](https://github.com/bajiyikouchengzi/ClipLite/releases/tag/v1.3.0) · macOS 14+, Apple Silicon and Intel.

Drag ClipLite into Applications, eject the disk image and open the installed app. This release is ad hoc signed, **not Developer ID signed or notarized**. For an unidentified-developer alert, first verify the source and checksum. If you trust the file, follow [Apple’s instructions](https://support.apple.com/en-us/102445) for **Privacy & Security → Open Anyway**. Managed Macs may restrict this. Do not proceed if the checksum differs or macOS reports damage or malware.

Choose **检查更新…** (Check for Updates) in the menu bar or settings. [Sparkle](https://sparkle-project.org/) checks GitHub on request and verifies the signed feed and archive before installation. No clipboard content is sent. Save drafts and any in-memory history you need before restarting. Older builds without the updater require a one-time manual installation.

## What’s new in 1.3.0

- Split a spreadsheet row into a visual queue, reorder items, then press **⌃ ⌥ V** to paste one field at a time.
- Press **⌘ F** to filter by date, app, tag and favorites. Search recognized image text and tags with Pinyin initials.
- Use **⌘ K** to turn text or images into files, copy filenames or duplicate snippets. Preview template variables before saving.
- Raise the default **48 MiB** history budget to **96, 192 or 384 MiB**. When the byte budget is exceeded, older non-favorite images are evicted first. [Benchmarks (中文)](docs/performance-1.3.0.md)

[Changelog (中文)](CHANGELOG.md) · [User guide (中文)](docs/guide.md)

## What’s new in 1.2.0

- The previous list stays visible until new results are ready. During consecutive copies, median capture time fell from **233 ms to 53.2 ms**. Polling slows down again when idle. [Changelog (中文)](CHANGELOG.md)
- Newly detected sensitive text is masked and kept in memory for five minutes by default. Hold **Option** in the preview to reveal it, or choose to skip capture. Detection can miss sensitive content.
- View storage by content type and clear image and search caches in **设置 → 存储**.

## Resizing the panel

Drag a panel edge or the bottom-right corner to resize. The app remembers your dimensions when you release the mouse. You can also adjust the width and height in **设置 → 窗口**. Press **⌘ 0** to restore 590 × 466 pt without changing your other preferences. The preview adds 326 pt to the width.

## Build and run

Use macOS 14 or later with Xcode or its Command Line Tools (`xcode-select --install`). The script builds for your current architecture and signs locally. The first build downloads and verifies a pinned Sparkle release. Use `./build.sh --universal` to build both architectures.

```sh
git clone https://github.com/bajiyikouchengzi/ClipLite.git
cd ClipLite
./build.sh
open build/1.3.0/ClipLite.app
```

Copy two different pieces of text a second apart. Press **⌥ V**, select the older one with **↓**, then press **Return**. Paste it with **⌘ V**. To change the hotkey, open settings with **⌘ ,**. Automatic paste is optional and requires macOS Accessibility permission.

## Try it

- **Search:** type `today: app:Safari url:` to find links copied from Safari today, or `jtb` to match 剪贴板 by its Pinyin initials.
- **Navigate:** use **← / →** to switch categories when the search field is empty, or **⌘ [ / ⌘ ]** to keep your query. Press **⌥ Space** to toggle the preview.
- **Transform:** press **⌘ K** on an image to extract text or scan a QR code. On text, format JSON, remove duplicate lines or generate a QR code.
- **Sequential paste:** mark text or links with **⌘ J**, start the queue with **⌘ ⇧ J**, then press **⌃ ⌥ V** once per entry.
- **Combine:** mark entries with **⌘ J**, then press **Return** to join text or stack images in selection order.
- **Reuse:** press **⌘ N** to create a snippet. Templates support `{{date}}`, `{{time}}`, `{{datetime}}`, `{{weekday}}`, `{{timestamp}}`, `{{uuid}}` and `{{clipboard}}`.

## Privacy

History stays in memory by default (500 entries, up to 48 MiB of payload). Quitting clears it. Optional local SQLite storage and per-entry AES-GCM encryption are separate settings. The key is stored in the Mac’s Keychain. **Snippets and exports are plaintext**, even with history encryption enabled. Pause capture from the menu bar before copying secrets.

## Development

Run `./test.sh` in a macOS desktop session. Tests use a separate pasteboard, generated images and temporary storage. After building, run `./package.sh` to create local ZIP and DMG files with SHA-256 checksums.

[User guide (中文)](docs/guide.md) · [Contributing (中文)](CONTRIBUTING.md) · [Issues](https://github.com/bajiyikouchengzi/ClipLite/issues/new/choose) · [Report a security issue privately](SECURITY.md)

[MIT License](LICENSE) © 2026 ClipLite contributors

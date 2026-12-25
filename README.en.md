<p align="center">
  <img src="docs/images/icon.png" width="100" alt="ClipLite icon">
</p>

<h1 align="center">ClipLite</h1>

<p align="center">
  <strong>Press ⌥ V to find what you copied earlier.</strong><br>
  A native macOS menu bar clipboard manager with Pinyin search and on-device OCR.
</p>

<p align="center">
  <a href="README.md">简体中文</a> · English · <a href="LICENSE">MIT</a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/dark-json.png">
    <img src="docs/images/light-json.png" width="916" alt="Clipboard history and a formatted JSON preview">
  </picture>
</p>

ClipLite uses SwiftUI and AppKit. It needs no account, network service or third-party runtime. The app interface is currently in Simplified Chinese.

## Build and run

Use macOS 14 or later with Xcode or its Command Line Tools (`xcode-select --install`). The script builds for your current architecture and signs locally. There is no notarized binary release yet.

```sh
git clone https://github.com/bajiyikouchengzi/ClipLite.git
cd ClipLite
./build.sh
open build/1.0.0/ClipLite.app
```

Copy two different pieces of text a second apart. Press **⌥ V**, select the older one with **↓**, then press **Return**. Paste it with **⌘ V**. To change the hotkey, open settings with **⌘ ,**. Automatic paste is optional and requires macOS Accessibility permission.

## Try it

- **Search:** type `today: app:Safari url:` to find links copied from Safari today, or `jtb` to match 剪贴板 by its Pinyin initials.
- **Navigate:** use **← / →** to switch categories when the search field is empty, or **⌘ [ / ⌘ ]** to keep your query. Press **⌥ Space** to toggle the preview.
- **Transform:** press **⌘ K** on an image to extract text or scan a QR code. On text, format JSON, remove duplicate lines or generate a QR code.
- **Combine:** mark entries with **⌘ J**, then press **Return** to join text or stack images in selection order.
- **Reuse:** press **⌘ N** to create a snippet. Templates support `{{date}}`, `{{time}}`, `{{uuid}}` and `{{clipboard}}`.

## Privacy

History stays in memory by default (500 entries, up to 48 MiB of payload). Quitting clears it. Optional local SQLite storage and per-entry AES-GCM encryption are separate settings. The key is stored in the Mac’s Keychain. **Snippets and exports are plaintext**, even with history encryption enabled. Pause capture from the menu bar before copying secrets.

## Development

Run `./test.sh` in a macOS desktop session. Tests use a separate pasteboard, generated images and temporary storage. After building, run `./package.sh` to create local ZIP and DMG files with SHA-256 checksums.

[User guide (中文)](docs/guide.md) · [Contributing (中文)](CONTRIBUTING.md) · [Issues](https://github.com/bajiyikouchengzi/ClipLite/issues/new/choose) · [Report a security issue privately](SECURITY.md)

[MIT License](LICENSE) © 2026 ClipLite contributors

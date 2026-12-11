# MacPad

[![macOS 14 tests](https://github.com/nks-hub/nks-macpad/actions/workflows/macos-14.yml/badge.svg)](https://github.com/nks-hub/nks-macpad/actions/workflows/macos-14.yml)
[![Deployment target](https://img.shields.io/badge/target-macOS%2014-111827.svg)](#requirements)
[![Swift](https://img.shields.io/badge/Swift-AppKit-F05138.svg?logo=swift&logoColor=white)](https://developer.apple.com/documentation/appkit)
[![Version](https://img.shields.io/badge/version-0.2.2-orange.svg)](#installation)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

> Native tabbed text editor for macOS with draft recovery, pinned notes and Windows 11 Notepad-style controls. Swift + AppKit, no external dependencies.

![MacPad in light mode with a pinned note and three tabs](docs/screenshots/macpad-light.png)

<details>
<summary>Dark mode</summary>

![MacPad in dark mode](docs/screenshots/macpad-dark.png)

</details>

---

## Features

- 🗂️ **Tabbed notes** - New tabs, pinning, custom draft names, moving tabs between windows, reopening closed files
- ↔️ **Split editor** - Two editable panes with independent selection and scrolling; the same document shares text, identity and undo
- 📄 **Plain text files** - Open, Save, Save As, Save All; UTF-8, UTF-16 and Windows-1250 with encoding, BOM and line endings preserved
- 🖨️ **Files and printing** - Recent files, drag files into the editor and print through the system dialog, including Save as PDF
- 🔀 **Compare with disk** - Read-only versions with marked line differences; reload or overwrite only after checking that both versions are still current
- 🕘 **Saved version history** - Optional previous file versions, restored as new drafts; limited to 20 per file, 30 days and 100 MiB in total
- 💾 **Draft recovery** - Restores drafts, tab order, selection and scroll position after relaunch; recovery copies never touch the original file
- 🔍 **Search** - Find and replace in the current document, search across all open tabs and jump straight to a match
- 📝 **Markdown preview** - Read-only headings, lists, tasks and inline formatting beside the source, using the macOS Foundation parser
- ⌨️ **Keyboard navigation** - Tab switcher, command palette, macOS shortcuts and selected Windows-style Ctrl shortcuts
- ✂️ **Line operations** - Insert date/time, duplicate, move, sort and remove exact duplicates; all undoable
- 🎨 **Workspace** - Light, dark and system appearance, font, zoom, word wrap, line numbers, focus mode and always-on-top
- ⚡ **Quick note** - Compact window, optional menu bar item and configurable global shortcut; works only while MacPad is running
- 🔄 **Updates** - Daily check of GitHub releases; installs after you confirm, or in the background at the next quit if you turn that on, only if the download has the installed app's Developer ID signature and passes Gatekeeper; drafts are restored afterwards
- 🌐 **Localization** - English and Czech UI

## Requirements

- macOS 14 or later on Apple Silicon; automated tests verified on 14.8.9 and 15.7.4, GUI acceptance on 15.7.4
- Intel is not supported by the arm64 package
- Xcode (tested with 16.2 and 26.3) and [XcodeGen](https://github.com/yonaskolb/XcodeGen) 2.44.1 for building
- No runtime dependencies beyond AppKit, Foundation, CryptoKit and Carbon

## Installation

Download `MacPad-<version>-arm64-*.zip` from [Releases](https://github.com/nks-hub/nks-macpad/releases/latest), unzip it and move MacPad.app to Applications. The package is signed with a Developer ID and notarized by Apple. Version 0.2.1 and later check for releases themselves; 0.2.0 users should install the current version by hand once.

To build from source:

```sh
git clone https://github.com/nks-hub/nks-macpad.git
cd nks-macpad
bash scripts/build.sh build
open build/DerivedData/Build/Products/Debug/MacPad.app
```

XcodeGen must be in `PATH`, or set `XCODEGEN` to its executable. The script generates the project from `project.yml`; the generated `MacPad.xcodeproj` and build output are not tracked in Git.

Bundle identifiers: `com.nkshub.macpad` (app) and `com.nkshub.macpad.core` (shared framework).

## Usage

### Keyboard shortcuts

| Action | Shortcut |
|--------|----------|
| New tab / new window | ⌘N or ⌘T / ⇧⌘N |
| Open / Save / Save As | ⌘O / ⌘S / ⇧⌘S |
| Save All | ⌥⌘S |
| Close tab / window | ⌘W / ⇧⌘W |
| Find / Replace | ⌘F / ⌥⌘F |
| Find in all tabs | ⇧⌘F |
| Tab switcher / command palette | ⌘K / ⇧⌘P |
| Next / previous tab | ⇧⌘] / ⇧⌘[ |
| Reopen closed file | ⇧⌘T |
| Undo / Redo | ⌘Z / ⇧⌘Z |
| Print | ⌘P |

Ctrl aliases (Ctrl+C, Ctrl+V, Ctrl+S, Ctrl+F, Ctrl+Tab and others) work only while the editor has focus. They replace the macOS Ctrl text keys there, so Ctrl+A selects all instead of moving to the line start; turn them off in **Settings → Editor** to get the macOS behaviour back. The quick note global shortcut is off until you set it and must include ⌘ or ⌃; combinations that MacPad's menus already use are refused.

In the search-all field, ↓ and ↑ move through the results and Return opens the highlighted one.

Closing a window with recovery on keeps its tabs in the session without asking. **Window → Reopen closed window** brings back the most recently closed one, also after a relaunch.

Enable the menu bar icon in **Settings → Recovery and shortcuts**. Clicking it opens the same quick note each time; Escape saves its recovery snapshot, hides the window and returns focus to the previous app. macOS may hide the icon when the menu bar is full; the global shortcut and command palette remain available.

Use **View → Split editor** to open a second pane. Each pane has a document selector; tabs and commands act on the pane marked active. **View → Switch editor pane** moves focus between them. Escape closes the Markdown preview first, if open, then the split. Split layout is temporary; relaunch restores documents and the last active document's cursor.

The Open dialog includes an encoding selector and a text preview. Automatic mode reads a BOM or strict UTF-8. Choose UTF-16 LE/BE for files without a BOM, or Windows-1250 for legacy text. Invalid input prompts for an encoding before opening; a BOM takes precedence over the selection.

## Saving and Privacy

- Files on disk change only after an explicit save. If another program modifies an open file, MacPad reports the conflict; a change during the atomic replace is kept in a separate copy and its path is shown.
- **File → Compare with file on disk** shows both versions, line numbers, changed lines, encoding and line endings. A stale comparison must be refreshed before reloading or overwriting. Save a copy remains available; there is no automatic merge.
- Drafts live in `~/Library/Application Support/MacPad`. They are not encrypted, and other apps running under your account can read them without a privacy prompt. Recovery can be turned off in Settings; discarding a draft removes it from both recovery copies.
- Saved version history is off by default. Enable it in **Settings → History** and open it from **File → Saved version history**. It stores previous file bytes in the local `History` subfolder without encryption. Limits are applied at launch, when saving and when opening history. Delete one file's history from the File menu or all history from Settings; turning recording off keeps existing versions. Discarded unsaved edits are never archived.
- **View → Markdown preview** leaves the source unchanged. HTML is shown as text and images as labels; neither loads resources. Only HTTP/HTTPS links are clickable, and they open the system browser after a click. The preview uses Foundation and AppKit without a web view or an additional parser dependency.
- No account, no cloud sync, no telemetry. Saving into a synced folder works, but concurrent edits can still conflict.
- Once a day MacPad requests the latest release from `api.github.com`; the request carries no note content. Turn it off in **Settings → Updates**, or use **MacPad → Check for Updates…** manually. An update replaces the app only after you confirm, or at the next quit when **Install updates automatically when quitting** is on, and only after its code signature matches the running app's designated requirement; the staged copy is checked again just before the swap. Development builds are not signed, so they only link to the release page.

## Testing

```sh
bash scripts/build.sh test
CONFIGURATION=Release bash scripts/build.sh test
```

Revision `78f9efb` passed 158 automated tests (51 core, 107 AppKit) on macOS 27.2.1 with Xcode 27.2 in Release. On that system `orderOut` starts a window animation on a GCD thread that never finishes inside `xctest`; after about 60 closed test windows the 64-thread pool was exhausted, so the test bundle turns off automatic window animations. Revision `1b8cf91` passed 143 automated tests on macOS 15.7.4 in Release: 48 for the file layer, recovery, history and line comparison, 95 for AppKit, lifecycle, split editing, Markdown, printing, keyboard navigation, contrast and performance. GUI checks also cover PDF output, the menu bar quick note, search results, settings and window controls with VoiceOver in English and Czech. On an Apple M1 Pro, opening a 50 MiB file with short ASCII lines takes 746 ms (median) and inserting a character at the end 8 ms; in a 10 MiB file of Czech text the insert takes 24 ms. Details and measurement limits are in [docs/VALIDATION.md](docs/VALIDATION.md).

Set `MACPAD_SESSION_DIR` to a separate folder for isolated test runs. Do not use real personal notes as test data.

Cold-start acceptance is still open. After clearing the disk cache on the same M1 Pro, the empty editor took 1,775 ms at the median of five runs, above the 1,000 ms target. These runs used an isolated app copy and did not include an OS restart. The Windows Notepad 11.2607.14.0 comparison now covers file operations, part of recovery including forced termination, read-only files, external edits, find/replace and Unicode cursor positions; the full comparison and physical-keyboard checks remain open. See [the validation record](docs/VALIDATION.md) for the method and remaining gaps.

The `macOS 14 tests` GitHub Actions workflow can be started manually. Revision `49d513c` passed all 143 tests on macOS 14.8.9 ARM with Xcode 16.2 and XcodeGen 2.44.1 ([run](https://github.com/nks-hub/nks-macpad/actions/runs/38153467337)). This is automated coverage, not a repeat of the manual GUI walkthrough. GitHub plans to retire that runner on November 2, 2026; the workflow will need a replacement after that date.

`bash scripts/release.sh --help` describes release packaging. It requires a Developer ID Application identity in `SIGN_IDENTITY` and a notarytool keychain profile in `NOTARY_PROFILE`. The script builds a clean Git revision for Apple Silicon, signs and notarizes it, checks Gatekeeper, then places a ZIP, SHA-256 checksum and revision manifest in `dist`. It does not publish a release. To publish, attach the ZIP to a GitHub release tagged `v<version>` (for example `gh release create v0.2.0 dist/MacPad-0.2.0-arm64-*/MacPad-*.zip`). The in-app updater reads the latest non-draft release and needs an asset named `MacPad-<version>-arm64-*.zip` whose app reports the same version. Version 0.1.0 from `3206e99` passed signing, notarization, quarantined launch and replacement of an earlier development build on macOS 15.7.4. That package predates the printing, keyboard navigation and contrast fixes; a release needs a new package from the accepted revision. Remaining release gates are tracked in [TODO.md](TODO.md), including the Windows reference, remaining performance checks and physical keyboards.

## Contributing

Contributions are welcome! For major changes, please open an issue first.

1. Fork the repository
2. Create your feature branch (`git checkout -b feature/amazing-feature`)
3. Commit your changes (`git commit -m 'feat: description'`)
4. Push to the branch (`git push origin feature/amazing-feature`)
5. Open a Pull Request

When reporting a bug, include the macOS version, architecture, app revision and steps to reproduce. Use made-up text in examples.

## Support

- 📧 **Email:** dev@nks-hub.cz
- 🐛 **Bug reports:** [GitHub Issues](https://github.com/nks-hub/nks-macpad/issues)
- ⭐ **Stars:** if you use MacPad, a star on GitHub helps other people find it.

## License

MIT License — see [LICENSE](LICENSE) for details.

## Star history

[![Star History Chart](https://api.star-history.com/svg?repos=nks-hub/nks-macpad&type=Date)](https://www.star-history.com/?repos=nks-hub%2Fnks-macpad&type=date)

---

<p align="center">
  Made with ❤️ by <a href="https://github.com/nks-hub">NKS Hub</a>
</p>

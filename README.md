<p align="center">
  <img src="./Assets/AppIcon.svg" alt="BetterTot app icon" width="128">
</p>

<h1 align="center">BetterTot</h1>

<p align="center">
  <strong>A fast, local-first scratchpad for the macOS menu bar.</strong>
</p>

<p align="center">
  <a href="https://github.com/saaivignesh20/BetterTot/actions/workflows/ci.yml"><img alt="CI status" src="https://github.com/saaivignesh20/BetterTot/actions/workflows/ci.yml/badge.svg"></a>
  <a href="./LICENSE"><img alt="Apache 2.0 license" src="https://img.shields.io/badge/license-Apache%202.0-blue.svg"></a>
  <img alt="macOS 13 or later" src="https://img.shields.io/badge/macOS-13%2B-black?logo=apple">
  <a href="https://github.com/saaivignesh20/BetterTot/releases/latest"><img alt="latest release" src="https://img.shields.io/github/v/release/saaivignesh20/BetterTot"></a>
</p>

<p align="center">
  <img src="./Assets/BetterTot-screenshot.png" alt="BetterTot scratchpad with checklists, pad colors, and compact controls" width="520">
</p>

<p align="center">
  <a href="https://saaivignesh20.github.io/BetterTot/"><strong>Website and download</strong></a>
</p>

BetterTot keeps seven lightweight text pads one shortcut away. It is a native
AppKit application with no BetterTot account or analytics.

> [!IMPORTANT]
> BetterTot releases are ad-hoc signed and are not notarized by Apple. macOS
> may require explicit approval in Privacy & Security before first launch.

## Install

Get the installer from the [BetterTot website](https://saaivignesh20.github.io/BetterTot/),
or download the ZIP or installer package from the
[latest GitHub release](https://github.com/saaivignesh20/BetterTot/releases/latest),
then verify it with the published SHA-256 checksum. The package installs
BetterTot in `/Applications`; the ZIP can be extracted and moved there
manually.

BetterTot currently has no Apple Developer ID signature: the app is ad-hoc
signed, the installer package is unsigned, and neither is notarized. After you
verify that the downloaded file's SHA-256 value matches the release checksum:

1. Open the `.pkg` and attempt the installation normally.
2. If macOS blocks it, open **System Settings → Privacy & Security**.
3. In **Security**, click **Open Anyway**, authenticate, then confirm **Open**.

Only override the warning for a checksum-verified download from this repository.
Apple documents this one-time exception in
[Open an app by overriding security settings](https://support.apple.com/guide/mac-help/open-an-app-by-overriding-security-settings-mh40617/mac).
Never disable Gatekeeper globally.

## Build from Source

Requires macOS 13 or later and a compatible Xcode toolchain.

```sh
git clone https://github.com/saaivignesh20/BetterTot.git
cd BetterTot
scripts/bundle.sh
scripts/build-and-install.sh
```

`scripts/build-and-install.sh` builds `dist/BetterTot.app`, creates the matching
local `.pkg`, safely replaces `/Applications/BetterTot.app`, and relaunches the
installed copy. Use `scripts/bundle.sh` by itself when you only need an app
bundle and do not want to update the installed application.

## Features

- Seven color-coded scratchpads available from the menu bar
- Custom pad names and colors with immediate panel updates
- Global, configurable keyboard shortcut
- Pinning by dragging, with position restored between launches
- Per-pad undo history, selection, and scroll position
- Footer controls for bulleted, numbered, and checkbox lists
- Native inline checkboxes backed by portable Markdown task-list text
- Live Markdown styling for headings, bold, italic, strikethrough, underline,
  inline code, fenced code blocks, Markdown links, and bare web links;
  `snake_case`, URLs, and code stay literal, and `\*` escapes a marker
- Quick bar (`Option-Shift-Space`) in the middle of the screen, from any app: ask
  AI, save a note, or save a link with its title and a short summary
- One-line ask box (`Command-K`) that also finds notes and actions as you type
- Ask AI about a selection, a note, or all notes with Apple's on-device model
  (macOS 26 or later with Apple Intelligence); notes never leave the Mac
- Liquid Glass panel on macOS 26 and later
- Optional Apple Writing Tools and Siri support on compatible Macs running macOS 15.1 or later
- Crash recovery through an append-only journal
- Atomic local saves with rolling iCloud Drive backups
- Optional AES-256 encryption for notes and new backups, with a password, Touch ID
  and, in signed builds, iCloud Keychain; a lost password cannot be recovered
- Fixed, app-owned backup location that survives updates and reinstalls
- Plain-text import and export
- Native settings for behavior, pads, editing, storage, and updates
- Daily release checks in bundled builds plus a manual check action
- Versioned ZIP and macOS installer artifacts for tagged builds

## Planned Features

- Additional Markdown syntax highlighting
- Shortcuts app actions
- URL scheme
- Command-line helper
- Optional automatic updater
- Live iCloud synchronization beyond rolling backups
- iOS companion app

## Keyboard Shortcuts

| Shortcut | Action |
|---|---|
| `Option-Command-Space` | Toggle BetterTot |
| `Option-Shift-Space` | Open or close the quick bar |
| `Return` / `Command-Return` / `Tab` | In the quick bar: ask / save / choose the note |
| `Command-1` ... `Command-7` | Select a pad |
| `Control-Shift-Tab` / `Control-Tab` | Select the previous / next pad |
| `Shift-Command-C` | Copy the entire pad |
| `Shift-Command-Delete` | Clear the pad |
| `Command-P` | Pin or unpin |
| `Command-K` | Open or close the ask box |
| `Tab` / `Command-Return` | In the ask box, switch to all notes / ask all notes |
| `Command-W` | Close the panel |
| `Command-Return` | Toggle the checkbox on the current line |
| `Command-B` | Toggle bold Markdown styling |
| `Command-I` | Toggle italic Markdown styling |
| `Command-U` | Toggle underline styling |
| `Shift-Command-X` | Toggle strikethrough styling |
| `Escape` | Dismiss an unpinned panel |

Standard macOS editing shortcuts remain available. The pad-switching shortcuts
do not override line-start and line-end navigation in the editor.

## Data and Privacy

BetterTot stores its data in:

```text
~/Library/Application Support/BetterTot/
├── Pads/              # one file per pad, UTF-8 text or encrypted
├── Journal/           # crash-recovery snapshots
├── vault.json         # only with encryption: the locked key
└── workspace.json     # pad metadata and UI state
```

Backups are stored only in the deterministic iCloud Drive folder
`BetterTot Backups (org.bettertot.BetterTot)`. Local pad and journal data stays
in Application Support, so editing continues without iCloud and normal app
updates or reinstalls do not remove it. Bundled builds check GitHub's public
Releases API at most once per 24 hours; the manual check remains available. The
quick bar opens a web page only when you ask about its link or save it.
BetterTot never downloads or installs an update automatically. See the complete
[privacy documentation](docs/PRIVACY.md).

## Development

```sh
swift run                  # run from source
scripts/test.sh            # tests and the enforced 80% coverage gate
scripts/bundle.sh          # build an ad-hoc-signed app bundle
scripts/build-and-install.sh # build the app and PKG, then update /Applications
scripts/release.sh         # build and verify the release ZIP, PKG, and checksum
```

The test suite covers persistence, recovery, backups, imports, shortcuts,
settings, update checks, and release tooling. See [SPEC.md](SPEC.md) for the
implemented behavior and architecture, and [PLAN.md](PLAN.md) for project
history and future phases.

## Documentation

- [BetterTot website](https://saaivignesh20.github.io/BetterTot/)
- [Contributing](CONTRIBUTION.md)
- [Security policy](SECURITY.md)
- [Manual testing](docs/MANUAL_TESTING.md)
- [Privacy](docs/PRIVACY.md)
- [Release runbook](docs/RELEASE.md)

## License

Licensed under the [Apache License 2.0](LICENSE). See [NOTICE](NOTICE) for
attribution.

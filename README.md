<div align="center">

<img src="./Apps/MainApp/Resources/AppIcon.png" alt="MacBreeze" width="128" height="128" />

# MacBreeze

**A lightweight, native, local-first system cleaner and menu bar monitor for macOS.**
Pure Swift, three processes, about 12–25 MB for the menu bar part, and nothing at all once the main window is closed.

[![CI](https://github.com/xmllein/MacBreeze/actions/workflows/ci.yml/badge.svg)](https://github.com/xmllein/MacBreeze/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/xmllein/MacBreeze)](https://github.com/xmllein/MacBreeze/releases)
[![macOS 13+](https://img.shields.io/badge/macOS-13.0%2B-000000?logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Swift 6](https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white)](https://swift.org)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](./LICENSE)
[![Local-first](https://img.shields.io/badge/Privacy-Local--first-2EA44F)](#privacy--safety)

**[Website](https://xmllein.github.io/MacBreeze/)** · [Download](https://github.com/xmllein/MacBreeze/releases/latest) · [Privacy](https://xmllein.github.io/MacBreeze/privacy.html)

**English** | [简体中文](./README.zh-CN.md) | [繁體中文](./README.zh-TW.md)

</div>

> The app's interface is in Simplified Chinese for now. English and Traditional Chinese UI are planned.

---

## Install

**Homebrew**

```bash
brew tap xmllein/macbreeze https://github.com/xmllein/MacBreeze
brew install --cask macbreeze
```

**Download**: get the Apple Silicon (`arm64`) or Universal `.dmg` from [GitHub Releases](https://github.com/xmllein/MacBreeze/releases) and drag MacBreeze into Applications.

Requires **macOS 13** or later. Releases built with an Apple Developer ID are signed and notarized; an unsigned test build has to be allowed once under *System Settings → Privacy & Security → Open Anyway*. Until the first release is published, [build from source](#build-from-source).

---

## Why MacBreeze?

- **See before you delete**: every cleanup scans first, lists what it found, and waits for you to confirm. Large files, duplicates, similar photos, and uninstall leftovers go to the Trash by default, so you can get them back.
- **Runs on your Mac, offline**: no account, no telemetry, no analytics. The only network request is the speed test you start yourself. [Details](#privacy--safety)
- **Native and light**: AppKit and SwiftUI, with system metrics read straight from Mach, BSD, and IOKit instead of polling subprocesses. The menu bar part stays around 12–25 MB; the main window quits when you close it.
- **Open cleanup rules**: Smart Scan rules are plain JSON. Anyone can add an app's cache paths, and you can drop your own rules in a folder to override the built-in ones.

---

## Features

| Feature | What it does |
| :--- | :--- |
| **Smart Scan** | Rule-based scan of system caches, logs, the Trash, installers in Downloads, iOS backups, and caches of Xcode, VS Code, WeChat, Homebrew, and browsers. Results are sorted by size; *recommended* rules are preselected, *cautious* ones are yours to pick. |
| **Uninstaller** | Lists installed apps and moves an app together with its preferences, caches, containers, and launch agents to the Trash. When you drag an app to the Trash yourself, the menu bar offers to clean up what it left behind. |
| **Large Files** | Finds files over 50 MB, grouped by type, and moves the ones you pick to the Trash. |
| **Duplicate Files** | Compares size, then a 4 KB head-and-tail hash, then a full SHA-256; keeps the newest, the oldest, or the copy with the shortest path. |
| **Similar Photos** | Groups bursts and near-duplicates with an on-device 64-bit perceptual hash (dHash) and suggests the sharpest shot to keep. Scans image folders or the Photos library; library photos you delete go to its Recently Deleted album. |
| **Space Analyzer** | Drill down the folder tree to see where the space went, and move folders to the Trash from there. |
| **Startup Items** | Shows user and system launch agents and daemons; turn off or remove the user-level ones. |
| **Privacy Guard** | Watches camera, microphone, and screen recording use in real time and points out the apps likely using them. |
| **Network Speed Test** | Measures latency, jitter, download, and upload, and keeps a history. |
| **Menu Bar Monitor** | CPU, memory pressure, network throughput, disk space, temperature and fans, top processes; a quick cleanable-space estimate, a quick speed test, and memory release. |

---

## Privacy & Safety

MacBreeze is **offline by default**:

- **No account, no telemetry, no analytics.**
- **Scanning and cleaning happen on your Mac**; file lists never leave it.
- **One network request**: when you click *Speed Test*, it connects to `speed.cloudflare.com` and `www.apple.com` to measure speed and latency. Nothing personal is sent.
- **Settings stay on your Mac** in `~/Library/Preferences/com.macbreeze.*.plist`; your own cleanup rules go in `~/Library/Application Support/MacBreeze/rules/`.

How deletion is kept safe:

- Every deletion goes through `PathSafetyGuard`, which refuses system folders, your home folder itself, and top-level folders such as Desktop, Documents, and Downloads.
- Smart Scan deletes only what a rule matched: a rule limited to some file extensions deletes those files one by one, and excluded subfolders are kept. Smart Scan removes caches and logs **without** going through the Trash; every other feature uses the Trash by default.
- Anything that needs root goes to a separate privileged helper (`PrivilegedHelper`) that accepts only allow-listed system cache and diagnostics paths and quits after 30 idle seconds.
  > The helper is optional and off by default. Install it from *Settings & Permissions* and allow it in *System Settings → General → Login Items*; until then *System Diagnostics Logs*, leftovers under `/Library`, and deep memory release show as not ready. It only accepts connections from MacBreeze's own signed apps and refuses paths that pass through symbolic links (details in [SECURITY.md](./SECURITY.md)).

Report security issues privately as described in [SECURITY.md](./SECURITY.md).

---

## Permissions

| Permission | Needed for |
| :--- | :--- |
| **Full Disk Access** (recommended) | Scanning protected caches and containers under `~/Library`. Add MacBreeze in *System Settings → Privacy & Security → Full Disk Access*; the *Settings & Permissions* page shows the current status. Without it, some folders are skipped. |
| **Privileged helper** (optional) | Cleaning system-level caches and diagnostics and deep memory release. Click *Install helper* in *Settings & Permissions*, then turn MacBreeze on in *System Settings → General → Login Items* (macOS may ask for an administrator password). |

---

## Build from Source

Requires macOS 13+ and Swift 6 (Xcode 16 or matching Command Line Tools).

```bash
# Run all unit tests
make test

# Build and launch the menu bar agent and the main window from .build
make dev

# Assemble and ad-hoc sign dist/MacBreeze.app
make bundle

# Release DMG / ZIP / SHA256SUMS (signing and notarization: see the top of scripts/release.sh)
make dist VERSION=v0.1.0
```

<details>
<summary>Project structure</summary>

```text
MacBreeze/
├── Package.swift                 # SwiftPM manifest (macOS 13+, Swift 6 language mode)
├── Apps/
│   ├── MainApp/                  # Process B: main window (App / ViewModels / Views)
│   ├── MenuBarAgent/             # Process A: menu bar monitor (App / Controllers / Views)
│   └── PrivilegedHelper/         # Process C: on-demand root XPC helper (quits after 30 s idle)
├── Core/
│   ├── CoreKit/                  # Directory walker, path safety guard, byte formatter, shared settings
│   ├── DesignKit/                # Shared SwiftUI type scale
│   └── XPCKit/                   # Privileged helper XPC protocol and client
├── Modules/                      # 10 independent feature modules (*Kit), each with its own tests
├── Tests/                        # Per-module XCTest suites
├── assets/macos/                 # Info.plist for both .app bundles
├── scripts/                      # Dev run, bundling, release, Homebrew cask, warning check
├── Casks/macbreeze.rb            # Homebrew cask
└── docs/                         # Architecture notes and the project website (GitHub Pages)
```

More in [docs/ARCHITECTURE.md](./docs/ARCHITECTURE.md).

</details>

---

## Release History

See [CHANGELOG.md](./CHANGELOG.md). Have an idea? Open a [GitHub Issue](https://github.com/xmllein/MacBreeze/issues).

---

## Contributing & Security

- Development setup, cleanup rules, and feature modules: [CONTRIBUTING.md](./CONTRIBUTING.md)
- Community guidelines: [CODE_OF_CONDUCT.md](./CODE_OF_CONDUCT.md)
- Report a vulnerability privately: [SECURITY.md](./SECURITY.md)

---

## Acknowledgements

The architecture draws on [Tencent/lemon-cleaner](https://github.com/Tencent/lemon-cleaner) (process isolation and modular features), [exelban/stats](https://github.com/exelban/stats) (pluggable metric readers), and [alienator88/Pearcleaner](https://github.com/alienator88/Pearcleaner) (SwiftUI MVVM and safe-by-default deletion).

## License

[MIT License](./LICENSE)

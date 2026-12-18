# Architecture Overview

MacBreeze combines three proven macOS open-source design patterns into one pure Swift 6, low-memory app:

| Open-source reference | Idea adopted | Where it lives |
| :--- | :--- | :--- |
| **Tencent/lemon-cleaner** | Process isolation (`MainApp` / `MenuBarAgent` / `PrivilegedHelper`) and modular feature libraries | `Apps/*`, `Core/*`, `Modules/*` |
| **exelban/stats** | Pluggable metric readers that can be turned on and off one by one | `Modules/MonitorKit/Protocols/MetricReader.swift`, `Readers/` |
| **alienator88/Pearcleaner** | SwiftUI MVVM (`App/` / `ViewModels/` / `Views/`) and safe-by-default deletion | `Apps/MainApp/`, `Core/CoreKit/PathSafetyGuard.swift` |

## 1. Three Processes

```text
+--------------------------------------------------------------------+
| Process A: MenuBarAgent.app (LSUIElement, ~12–25 MB idle RSS)      |
|  - NSStatusItem + 1.5 s Mach/BSD/IOKit sampling                    |
|  - Popover SwiftUI view and icon caches torn down 5 s after close  |
|  - Trash watcher (uninstall leftovers), privacy device alerts      |
+--------------------------------+-----------------------------------+
                                 | opens on demand (--route <page>)
                                 v
+--------------------------------------------------------------------+
| Process B: MacBreeze.app main window (0 MB when closed)            |
|  - All cleanup features and settings; quits on last window close   |
+--------------------------------+-----------------------------------+
                                 | NSXPCConnection (on demand)
                                 v
+--------------------------------------------------------------------+
| Process C: PrivilegedHelper (root, 0 MB idle, 30 s auto-exit)      |
|  - Allow-listed root path deletion and /usr/sbin/purge             |
|  - Not installed by the app yet (see "Privileged helper status")   |
+--------------------------------------------------------------------+
```

`MainApp` and `MenuBarAgent` share settings through the `com.macbreeze.shared` and `com.macbreeze.privacy` user defaults suites.

## 2. Dependency Graph

```text
Apps/MainApp ─────────┐
Apps/MenuBarAgent ────┼──▶ Modules/*Kit ──▶ Core/CoreKit
Apps/PrivilegedHelper ┘          │
                                 └──────▶ Core/XPCKit   (JunkCleanKit, UninstallerKit only)
```

- **`Core/CoreKit`**: shared primitives with no dependencies: `FastDirectoryWalker` (`fts_open` scanning and exact deletion targets), `PathSafetyGuard`, `ByteFormatter`, `FeatureDescriptor`, shared settings, `ResourceBundleLocator`.
- **`Core/XPCKit`**: `PrivilegedHelperProtocol` and the async `PrivilegedHelperClient`.
- **`Modules/*Kit`**: feature libraries. Each depends only on Core and never on another module, and each has its own test target in `Tests/`.

| Module | Engine | Used by |
| :--- | :--- | :--- |
| `MonitorKit` | CPU, memory, network, disk, SMC sensors, processes | MainApp, MenuBarAgent |
| `JunkCleanKit` | JSON rule loader, streaming scanner, cleaner | MainApp, MenuBarAgent |
| `UninstallerKit` | Installed apps, leftover matching, Trash watcher, uninstaller | MainApp, MenuBarAgent |
| `SpaceAnalyzerKit` | Folder size tree | MainApp |
| `LargeFileKit` | Large file finder | MainApp |
| `StartupKit` | Launch agents and daemons, `launchctl` enable/disable | MainApp |
| `DuplicateFileKit` | Size → 4 KB head/tail hash → full SHA-256 | MainApp |
| `SimilarPhotoKit` | 64-bit dHash and sharpness scoring | MainApp |
| `PrivacyGuardKit` | Camera, microphone, screen recording usage | MainApp, MenuBarAgent |
| `NetworkSpeedKit` | Latency, jitter, download, upload, history | MainApp, MenuBarAgent |

## 3. Deletion Safety

1. **Scan, then confirm.** Engines return what they found; nothing is removed until the user confirms in the UI.
2. **Exact targets.** Smart Scan recomputes what to delete from the rule at clean time (`FastDirectoryWalker.deletionTargets`): rules with `onlyExtensions` delete matching files one by one, and nested `excludeSubpaths` are kept. `RuleScanResult.topEntries` is a capped summary for display only.
3. **Path guard.** User-level deletions must pass `PathSafetyGuard.isSafeUserPath` (or `isSafeUninstallAppPath` for `.app` bundles); root deletions must pass `isSafePrivilegedPath`, checked again inside the helper.
4. **Trash first.** Every feature except Smart Scan uses `FileManager.trashItem`.

### Privileged helper status

The helper binary is bundled at `Contents/Library/LaunchServices/com.macbreeze.helper`, but nothing registers it with launchd yet, so root-only items report that the helper is not ready. Shipping it needs:

- registration through `SMAppService.daemon(plistName:)` with a bundled launchd plist;
- client code-signature checks in `listener(_:shouldAcceptNewConnection:)`;
- symlink-safe path checks (resolve and re-check before deleting).

## 4. Packaging

`scripts/build_app.sh` assembles:

```text
MacBreeze.app/Contents/
├── Info.plist                                  ← assets/macos/Info.plist
├── MacOS/MacBreeze                             ← MainApp
├── Resources/AppIcon.icns, *.bundle            ← SwiftPM resources (rules, icon)
└── Library/
    ├── LoginItems/MenuBarAgent.app             ← MenuBarAgent + assets/macos/MenuBarAgent-Info.plist
    └── LaunchServices/com.macbreeze.helper     ← PrivilegedHelper
```

It signs from the inside out (helper, agent, main app), ad-hoc by default or with a Developer ID and the hardened runtime. `scripts/release.sh` adds notarization, the DMG and ZIP, and checksums. SwiftPM's generated `Bundle.module` does not look in `Contents/Resources`, so code that loads resources asks `ResourceBundleLocator` first.

## 5. Memory and Concurrency

- `MenuBarAgent` builds its popover SwiftUI view only while it is open and releases it 5 s after it closes.
- Directory walks use `fts_open` with `FTS_PHYSICAL | FTS_XDEV`: symlinks are not followed and other volumes are not crossed.
- Every target compiles in the Swift 6 language mode with strict concurrency checking.

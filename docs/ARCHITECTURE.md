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
|  - Registered by MainApp via SMAppService, user-approved           |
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

- **`Core/DesignKit`**: the SwiftUI type scale (`AppTextStyle`, `Font.app(_:)`) shared by both apps. Labels pick one of its six levels instead of a point size.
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

The helper is optional and off until the user installs it from *Settings & Permissions*.

- **Registration.** `PrivilegedHelperManager` (MainApp) calls `SMAppService.daemon(plistName: "com.macbreeze.helper.plist")`. The plist (`assets/macos/com.macbreeze.helper.plist`, bundled at `Contents/Library/LaunchDaemons/`) sets `BundleProgram` to `Contents/Library/LaunchServices/com.macbreeze.helper` and the `com.macbreeze.helper` Mach service. The first registration leaves the service in `requiresApproval` until the user allows it in *System Settings → General → Login Items*; the settings page shows that state, links to the pane, and refreshes when the app becomes active. When the app runs outside a packaged `.app` (`swift run`), the page reports the helper as unavailable.
- **Client validation.** `listener(_:shouldAcceptNewConnection:)` sets a code-signing requirement on every connection, built by `HelperClientRequirement` (XPCKit) from the helper's own signature: with a team ID, `anchor apple generic`, the same team, and identifier `com.macbreeze.main` or `com.macbreeze.agent`; ad-hoc, those identifiers pinned to the cdhash of the bundled MainApp and MenuBarAgent. If the requirement cannot be built, every connection is refused.
- **Path checks.** `removeItems` runs each path through `PrivilegedPathValidator.resolve` (CoreKit): absolute, no `.`/`..`, strictly below an allow-listed folder, the folder canonicalized with `realpath`, every lower component checked with `lstat` and refused if it is a symlink, then `realpath` of the parent compared with the checked path and `PathSafetyGuard.isSafePrivilegedPath` applied to the result. `PrivilegedPathValidator.remove` deletes relative to directory descriptors opened with `O_NOFOLLOW` from `/`, without following symlinks or crossing volumes.
- **Freed bytes** come from `FastDirectoryWalker.scanDirectory` on the resolved path before deletion, not from the directory entry's own size.

## 4. Packaging

`scripts/build_app.sh` assembles:

```text
MacBreeze.app/Contents/
├── Info.plist                                  ← assets/macos/Info.plist
├── MacOS/MacBreeze                             ← MainApp
├── Resources/AppIcon.icns, *.bundle            ← SwiftPM resources (rules, icon)
└── Library/
    ├── LoginItems/MenuBarAgent.app             ← MenuBarAgent + assets/macos/MenuBarAgent-Info.plist
    ├── LaunchServices/com.macbreeze.helper     ← PrivilegedHelper
    └── LaunchDaemons/com.macbreeze.helper.plist ← assets/macos/com.macbreeze.helper.plist
```

It signs from the inside out (helper, agent, main app), ad-hoc by default or with a Developer ID and the hardened runtime. The helper trusts clients by signing identifier and team (or, ad-hoc, by the cdhash of the bundled copies), so the three are always signed together. `scripts/release.sh` adds notarization, the DMG and ZIP, and checksums. SwiftPM's generated `Bundle.module` does not look in `Contents/Resources`, so code that loads resources asks `ResourceBundleLocator` first.

## 5. Memory and Concurrency

- `MenuBarAgent` builds its popover SwiftUI view only while it is open and releases it 5 s after it closes.
- Directory walks use `fts_open` with `FTS_PHYSICAL | FTS_XDEV`: symlinks are not followed and other volumes are not crossed.
- Every target compiles in the Swift 6 language mode with strict concurrency checking.

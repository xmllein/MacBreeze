# Architecture Overview

MacBreeze synthesizes three proven macOS open-source design patterns into a single pure-Swift 6, ultra-low-memory architecture:

| Open-Source Reference | Adopted Design Idea | Where It Lives Here |
| :--- | :--- | :--- |
| **Tencent/lemon-cleaner** | 3-process isolation (`MainApp` / `MenuBarAgent` / `PrivilegedHelper`) + modular feature libraries (`localPod/`) | `Apps/*` + `Core/*` + `Modules/*` |
| **exelban/stats** | Pluggable hardware/system metric readers with independent enable/disable switches | `Modules/MonitorKit/Protocols/MetricReader.swift` & `Readers/` |
| **alienator88/Pearcleaner** | Clean SwiftUI MVVM (`App/` / `ViewModels/` / `Views/`), safe-by-default guards & dry-run support | `Apps/MainApp/` + `Core/CoreKit/PathSafetyGuard.swift` |

## 1. Three-Process Memory Isolation

```text
+-------------------------------------------------------------------+
| Process A: Apps/MenuBarAgent (LSUIElement, ~12–25 MB idle RSS)    |
|  - AppKit NSStatusItem + 1.5s lightweight Mach/BSD/IOKit sampling |
|  - Popover SwiftUI view + icon cache torn down 5s after close     |
+-------------------------------+-----------------------------------+
                                | on-demand launch
                                v
+-------------------------------------------------------------------+
| Process B: Apps/MainApp (0 MB when window closed)                 |
|  - Full cleanup UI & toolbox; terminates on last window close     |
+-------------------------------+-----------------------------------+
                                | NSXPCConnection (on-demand)
                                v
+-------------------------------------------------------------------+
| Process C: Apps/PrivilegedHelper (0 MB idle, 30s auto-exit)       |
|  - Whitelisted root path deletion & /usr/sbin/purge               |
+-------------------------------------------------------------------+
```

## 2. Dependency Graph

```text
Apps/MainApp         ──┐
Apps/MenuBarAgent    ──┼──▶ Modules/JunkCleanKit ──┐
                       ├──▶ Modules/MonitorKit   ──┼──▶ Core/CoreKit
Apps/PrivilegedHelper ─┴───────────────────────────┴──▶ Core/XPCKit
```

- **`Core/CoreKit`**: Zero-dependency shared primitives (`FastDirectoryWalker`, `PathSafetyGuard`, `ByteFormatter`, `FeatureDescriptor`).
- **`Core/XPCKit`**: `PrivilegedHelperProtocol` and async `PrivilegedHelperClient`.
- **`Modules/*`**: Independent feature libraries with per-module unit tests (`Tests/*Tests`). Future Phase 2/3 modules (`UninstallerKit`, `LargeFileKit`, `SpaceAnalyzerKit`, `DuplicateFileKit`, `SimilarPhotoKit`, `PrivacyGuardKit`) drop directly into `Modules/`.

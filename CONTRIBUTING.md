# Contributing to MacBreeze

Thank you for your interest in contributing! This project follows a modular open-source layout inspired by **Tencent/lemon-cleaner**, **exelban/stats**, and **alienator88/Pearcleaner**.

## 1. Adding a Cleanup Rule (No Swift Required)

Cleanup rules live as plain JSON files under `Modules/JunkCleanKit/Resources/rules/`:

- `system.json` — macOS system caches, logs, Trash, installers
- `apps.json` — third-party developer & desktop app caches (Xcode, VS Code, WeChat, Homebrew, etc.)
- `browsers.json` — browser caches (Chrome, Safari, Firefox, Arc, etc.)

To add a new app cache rule, append an entry to `apps.json`:

```json
{
  "id": "app_example",
  "category": "application",
  "name": "Example App 缓存",
  "description": "仅清理临时缓存，不影响用户数据",
  "riskLevel": "recommended",
  "requiresRoot": false,
  "paths": [
    "~/Library/Caches/com.example.app"
  ]
}
```

> You can also test custom rules locally without rebuilding by placing `.json` files in `~/Library/Application Support/MacBreeze/rules/`.

## 2. Adding a New Feature Module (Phase 2 / Phase 3)

1. Create a new library folder under `Modules/<FeatureName>Kit/`.
2. Depend only on `CoreKit` (and `XPCKit` if root access is needed) — never cross-depend between sibling feature modules.
3. Register the target and a matching `Tests/<FeatureName>KitTests/` test target in `Package.swift`.
4. Register its `FeatureDescriptor` in `Apps/MainApp/ViewModels/MainViewModel.swift`.

## 3. Memory & Concurrency Guidelines

- Keep `MenuBarAgent` idle RSS under **25 MB** (no eager SwiftUI views, no background timers for hidden UI).
- Use POSIX `fts_open` (`CoreKit.FastDirectoryWalker`) for directory traversal instead of `FileManager.enumerator`.
- All modules must compile cleanly under **Swift 6 strict concurrency** (`swift test`).

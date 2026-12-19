# Contributing to MacBreeze

Thank you for your interest in **MacBreeze**! Bug reports, cleanup rules, feature ideas, documentation, translations, and pull requests are all welcome.

## Development Environment

- **macOS 13.0+**
- **Swift 6** (Xcode 16 or matching Command Line Tools)

```bash
# Run all unit tests
make test                       # swift test

# List compiler warnings, once each (CI runs the same check)
make warnings                   # swift build --build-tests | ./scripts/check-warnings.sh

# Build and launch MenuBarAgent + MainApp straight from .build
make dev                        # ./scripts/dev-app.sh [--app | --agent] [--release]

# Assemble and ad-hoc sign dist/MacBreeze.app
make bundle                     # ./scripts/build_app.sh
```

> **Full Disk Access**: to scan protected folders while developing, add the binary you run (`.build/debug/MainApp`, or `dist/MacBreeze.app`) under *System Settings → Privacy & Security → Full Disk Access*.

## Project Principles

1. **Safe by default.** Anything that deletes goes through `CoreKit.PathSafetyGuard`, shows the user what it will remove first, and prefers `FileManager.trashItem` over `removeItem`. A change that widens what can be deleted needs a test that checks what is kept.
2. **Local-first.** No telemetry, analytics, accounts, or cloud services. The speed test is the only feature that talks to the network, and only when the user starts it.
3. **Low footprint.** Keep `MenuBarAgent` idle memory under **25 MB**: no eager SwiftUI views, no timers for hidden UI. Traverse folders with `CoreKit.FastDirectoryWalker` (`fts_open`), not `FileManager.enumerator`.
4. **Native stack only.** AppKit, SwiftUI, and system frameworks; no third-party dependencies.
5. **Swift 6 strict concurrency.** Every target builds in the Swift 6 language mode without warnings.

## Adding a Cleanup Rule (no Swift needed)

Rules are JSON files in `Modules/JunkCleanKit/Resources/rules/`:

| File | Contents |
| :--- | :--- |
| `system.json` | macOS caches, logs, Trash, installers, iOS backups |
| `apps.json` | Developer and desktop app caches (Xcode, VS Code, WeChat, Homebrew…) |
| `browsers.json` | Browser caches (Chrome, Safari…) |

```json
{
  "id": "app_example",
  "category": "application",
  "name": "Example App 缓存",
  "description": "仅清理临时缓存，不影响用户数据",
  "riskLevel": "recommended",
  "requiresRoot": false,
  "paths": ["~/Library/Caches/com.example.app"],
  "excludeSubpaths": ["Persistent"],
  "onlyExtensions": null
}
```

| Field | Meaning |
| :--- | :--- |
| `id` | Unique and stable. A user rule with the same `id` replaces the built-in one. |
| `category` | `system`, `application`, or `browser`. |
| `riskLevel` | `recommended` (preselected; the app rebuilds it with no loss) or `cautious` (the user decides). |
| `requiresRoot` | `true` only for paths under the privileged helper's allow-list (`/Library/Caches/`, `/Library/Logs/DiagnosticReports/`, `/var/db/diagnostics/`). |
| `paths` | Start with `~/` for the home folder. |
| `excludeSubpaths` | Paths relative to each entry in `paths`, nested ones included (`Google/Chrome`). They are neither counted nor deleted. |
| `onlyExtensions` | Count and delete only files with these extensions, one by one. |

Built-in rules also need an English `name` and `description`: add both to `Core/DesignKit/Resources/en.lproj/Rules.strings`, keyed by the Chinese text. Rules users add are shown as written.

Try a rule without rebuilding: put a `.json` file with the same shape (`{"version": "1.0.0", "rules": [...]}`) in `~/Library/Application Support/MacBreeze/rules/` and run Smart Scan. CI checks that every built-in rule file is valid JSON.

## Translating the Interface

The interface strings in the code are Simplified Chinese, the development language (`defaultLocalization: "zh-Hans"` in `Package.swift`). The Chinese text is the key; translations are in `Core/DesignKit/Resources/<language>.lproj/`:

| File | Contents |
| :--- | :--- |
| `Localizable.strings` | Every interface string, `"中文" = "English";` |
| `Localizable.stringsdict` | Strings with a count that need singular and plural forms in English |
| `Rules.strings` | Names and descriptions of the built-in Smart Scan rules |

`zh-Hans.lproj` is empty on purpose: Chinese is shown as written. `scripts/build_app.sh` copies the `.lproj` folders into both apps' `Contents/Resources`, and `make dev` copies them next to the binaries in `.build`.

- A string literal passed straight to SwiftUI (`Text("…")`, `Button("…")`, `Label`, `Toggle`, `.help`, `.alert`, a ternary of two literals) is looked up on its own.
- A string stored in a `String` (a `title:` parameter of our own views, a banner message, a model's `displayName`, an `NSMenuItem` title) is not: write `String(localized: "…")`. Mixing a literal with a `String` in one expression (`a ?? "…"`, `cond ? "…" : name`) makes the literal a plain `String` too.
- The key of an interpolated string replaces each value with a format specifier: `Int` becomes `%lld`, `String` becomes `%@`, and a literal `%` becomes `%%`. `Text("已选 \(count) 项")` is looked up as `"已选 %lld 项"`. Interpolate only `Int` and `String` in `String(localized:)`; convert other values first. A translation must keep the same specifiers in the same order.
- Never compare a displayed string in code, and never persist one; compare the value it came from.

To check a translation, run the packaged app in that language without changing the Mac's settings:

```bash
make bundle && dist/MacBreeze.app/Contents/MacOS/MacBreeze -AppleLanguages '(en)'
```

## Adding a Feature Module

1. Create `Modules/<Name>Kit/` with `Engine/` and `Models/`.
2. Depend only on `CoreKit` (and `XPCKit` if it needs root). Feature modules never depend on each other.
3. Register the library and a `Tests/<Name>KitTests/` test target in `Package.swift`.
4. Add a `FeatureDescriptor` in `Apps/MainApp/ViewModels/MainViewModel.swift` and a sidebar entry in `Apps/MainApp/Views/AppSidebarView.swift`.

## Pull Requests

1. Fork the repository and branch from `main` (`feat/jetbrains-rule`, `fix/uninstaller-match`).
2. Keep each PR focused.
3. Add or update tests in `Tests/<Module>Tests/` when you change an engine or model.
4. Run `make test` and `make warnings` and try the change in the app (`make dev`) before opening the PR.
5. Fill in the pull request template, with screenshots for UI changes.
6. Add a line under `## [Unreleased]` in `CHANGELOG.md` for anything users will notice.

## Releasing (maintainers)

1. Update `CHANGELOG.md` and set `CFBundleShortVersionString` in `assets/macos/Info.plist` and `assets/macos/MenuBarAgent-Info.plist`.
2. Tag and push: `git tag v0.2.0 && git push origin v0.2.0`.
3. `.github/workflows/release.yml` builds arm64 and universal DMG/ZIP files, signs and notarizes them when the secrets below are set, publishes the GitHub Release, and attaches `macbreeze.rb`. Commit that file to `Casks/` afterwards.

| Secret | Purpose |
| :--- | :--- |
| `DEVELOPER_ID_CERT_P12_BASE64`, `DEVELOPER_ID_CERT_PASSWORD` | Developer ID Application certificate (base64 `.p12`) |
| `DEVELOPER_ID_IDENTITY` | e.g. `Developer ID Application: Name (TEAMID)` |
| `APPLE_ID`, `APPLE_TEAM_ID`, `APPLE_APP_SPECIFIC_PASSWORD` | Notarization |

Locally, `make dist VERSION=v0.2.0` does the same; see the top of `scripts/release.sh` for the environment variables.

## Reporting Issues

- [Bug report](https://github.com/xmllein/MacBreeze/issues/new?template=bug_report.yml)
- [Feature request](https://github.com/xmllein/MacBreeze/issues/new?template=feature_request.yml)
- [Cleanup rule](https://github.com/xmllein/MacBreeze/issues/new?template=cleanup_rule.yml)
- Security vulnerabilities: follow [SECURITY.md](./SECURITY.md), not a public issue.

## License

By contributing, you agree that your contributions are licensed under the [MIT License](./LICENSE).

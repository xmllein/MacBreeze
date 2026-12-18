# Changelog

All notable changes to **MacBreeze** are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Changed
- **Smart Scan always asks before it deletes.** The confirmation says how many items and how much space, and that these files are deleted directly, not moved to the Trash. It used to ask only when a *cautious* item was selected. The button now reads *清理所选项*.
- **The menu bar asks before acting.** *Quick clean*, quitting an app from the process list, and cleaning an uninstalled app's leftovers each show a confirmation in the popover first; *Quick clean* offers to open the full list in Smart Scan.
- **The Uninstaller no longer preselects an app.** It used to select the first app on opening and the next app after an uninstall. When the chosen app is running, the confirmation says so and MacBreeze asks it to quit first; if it does not quit, nothing is removed.
- **Duplicate Files and Similar Photos keep at least one copy of every group.** Selecting the last kept copy is refused with a message, and a group whose every copy is selected is never sent to the Trash.
- **Scans keep running when you switch tools.** Smart Scan, Large Files, Duplicate Files, Similar Photos, Space Analyzer and the speed test used to stop as soon as you left their page and start over when you came back. They now finish in the background, the sidebar shows a spinner next to each one still running, and the home button reads *查看扫描进度* during a Smart Scan. A finished Smart Scan no longer pulls you away from the page you are on.
- **A stopped scan says so.** Stopping a scan used to show the empty result (for example *no files over 50 MB*); it now shows *扫描已取消* with a button to scan again, and the page does not start a new scan on its own.
- **Raising a size threshold keeps your selection.** In Large Files and Duplicate Files a higher minimum size now narrows the current list instead of scanning again; only a lower one scans again. Large Files shows how many files it has found while scanning.
- **One kind of checkbox.** Large Files, Duplicate Files and the Uninstaller use the same system checkbox as Smart Scan, and Similar Photos uses a matching badge; checked always means the item will be removed, in the accent color rather than red.
- **Layout is remembered.** The sidebar and the home tool panel open the way you left them.
- **One place for each setting.** The privacy and high-load switches live on the Privacy Guard page; *Settings & Permissions* shows which are on and links there. The Uninstaller's Trash watcher, which used to stop whenever you left its page, now runs for as long as the main window is open and no longer has its own switch.
- **The home sheet is only for the menu bar monitor.** It used to fall back to a generic Smart Scan description and a *coming soon* badge.
- **The Smart Scan summary tells what happened.** It no longer says space was freed when nothing was deleted. System-level items skipped because the privileged helper is not ready point to *Settings & Permissions*, and files that could not be deleted are listed with a Finder link instead of being blamed on Full Disk Access.

## [0.1.0] - 2026-12-18

### Added
- First public release: Smart Scan, Uninstaller with leftover detection, Large Files, Duplicate Files, Similar Photos, Space Analyzer, Startup Items, Privacy Guard, Network Speed Test, and the menu bar monitor.
- **Privileged helper can be installed.** *Settings & Permissions* registers it with `SMAppService` (macOS 13+) from a bundled launchd plist and shows when it is waiting for approval in *System Settings → Login Items*.
- **Release pipeline**: `scripts/release.sh` builds arm64 and universal DMG and ZIP files with `SHA256SUMS.txt`, and signs and notarizes them when a Developer ID is configured. Pushing a `v*` tag runs it in GitHub Actions and publishes the GitHub Release.
- **Homebrew cask** (`Casks/macbreeze.rb`), regenerated for each release by `scripts/update-homebrew-cask.sh`.
- **CI** validates the cleanup rule JSON, reports every compiler warning on its line (`scripts/check-warnings.sh`), runs the tests, and uploads an ad-hoc signed `MacBreeze.app` for each commit.
- `assets/macos/Info.plist` and `assets/macos/MenuBarAgent-Info.plist` hold both bundles' metadata, and the version is set in one place.
- Issue templates for bugs, feature requests, and cleanup rules; a pull request template; `SECURITY.md`; `CODE_OF_CONDUCT.md`.
- README in English, Simplified Chinese, and Traditional Chinese, and a project website under `docs/` with a privacy page.

### Security
- The privileged helper accepts XPC connections only from MacBreeze's own apps, checked by code signature (same team and identifier; cdhash for ad-hoc builds).
- The privileged helper refuses paths with `..` or with a symbolic link in any folder above the item, re-checks the `realpath` result against the allow-list, and deletes without following symlinks. It reports freed space recursively instead of the folder entry's size.

### Fixed
- **Smart Scan no longer deletes files its rules leave out.** A rule limited to some file extensions (such as *Installers in Downloads*) removed the whole folder that held a matching file; it now removes only the matching files. Subfolders excluded by a rule (such as `Google/Chrome` inside the caches folder) are kept instead of being removed with their parent folder.
- Smart Scan now cleans everything it counted. It used to stop after the 50 largest items of each rule.
- The packaged app finds its cleanup rules and icon in `Contents/Resources`. It used to look for them at the path where it was built, which does not exist on other Macs.

[Unreleased]: https://github.com/xmllein/MacBreeze/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/xmllein/MacBreeze/releases/tag/v0.1.0

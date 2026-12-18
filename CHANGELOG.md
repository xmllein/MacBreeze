# Changelog

All notable changes to **MacBreeze** are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- **Release pipeline**: `scripts/release.sh` builds arm64 and universal DMG and ZIP files with `SHA256SUMS.txt`, and signs and notarizes them when a Developer ID is configured. Pushing a `v*` tag runs it in GitHub Actions and publishes the GitHub Release.
- **Homebrew cask** (`Casks/macbreeze.rb`), regenerated for each release by `scripts/update-homebrew-cask.sh`.
- **CI** validates the cleanup rule JSON, reports every compiler warning on its line (`scripts/check-warnings.sh`), runs the tests, and uploads an ad-hoc signed `MacBreeze.app` for each commit.
- `assets/macos/Info.plist` and `assets/macos/MenuBarAgent-Info.plist` hold both bundles' metadata, and the version is set in one place.
- Issue templates for bugs, feature requests, and cleanup rules; a pull request template; `SECURITY.md`; `CODE_OF_CONDUCT.md`.
- README in English, Simplified Chinese, and Traditional Chinese, and a project website under `docs/` with a privacy page.
- **Privileged helper can be installed.** *Settings & Permissions* registers it with `SMAppService` (macOS 13+) from a bundled launchd plist and shows when it is waiting for approval in *System Settings → Login Items*.

### Security
- The privileged helper accepts XPC connections only from MacBreeze's own apps, checked by code signature (same team and identifier; cdhash for ad-hoc builds).
- The privileged helper refuses paths with `..` or with a symbolic link in any folder above the item, re-checks the `realpath` result against the allow-list, and deletes without following symlinks. It reports freed space recursively instead of the folder entry's size.

### Fixed
- **Smart Scan no longer deletes files its rules leave out.** A rule limited to some file extensions (such as *Installers in Downloads*) removed the whole folder that held a matching file; it now removes only the matching files. Subfolders excluded by a rule (such as `Google/Chrome` inside the caches folder) are kept instead of being removed with their parent folder.
- Smart Scan now cleans everything it counted. It used to stop after the 50 largest items of each rule.
- The packaged app finds its cleanup rules and icon in `Contents/Resources`. It used to look for them at the path where it was built, which does not exist on other Macs.

## [0.1.0] - 2026-12-18

### Added
- First public release: Smart Scan, Uninstaller with leftover detection, Large Files, Duplicate Files, Similar Photos, Space Analyzer, Startup Items, Privacy Guard, Network Speed Test, and the menu bar monitor.

[Unreleased]: https://github.com/xmllein/MacBreeze/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/xmllein/MacBreeze/releases/tag/v0.1.0

# Changelog

All notable changes to **MacBreeze** are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.2.0] - 2026-12-19

### Added
- **A hardware page.** *硬件信息* in the sidebar shows this Mac's model and macOS version, the chip with its performance and efficiency cores, the graphics, memory, the startup disk with free space, each display's resolution, and the battery's charge, cycle count and maximum capacity (marked *建议检查* below 80%). *拷贝信息* copies it all as text. Everything is read straight from the system (sysctl, IOKit, Metal), without running `system_profiler`. The menu bar popover's disk card and the menu bar's right-click menu link to it.
- **English interface.** The main window, the menu bar popover and menu, alerts, banners and the built-in Smart Scan rule names are now in English on a Mac set to English, and in Simplified Chinese on a Mac set to Chinese. With any other language, the app uses whichever of the two comes first in the Mac's preferred languages, and Chinese if neither is listed. Dates follow the Mac's region instead of always using the Chinese format. Counts use singular and plural forms in English. The strings live in `Core/DesignKit/Resources/<language>.lproj`, and `scripts/build_app.sh` copies them into both apps; see *Translating the Interface* in CONTRIBUTING.
- **A first-launch guide.** The first time the main window opens, a sheet shows whether Full Disk Access, the privileged helper and the menu bar monitor are set up, with a button for each, and explains that Smart Scan deletes caches directly while every other tool uses the Trash. It is not shown when the window was opened from the menu bar for a specific tool.
- **Smart Scan lists everything a rule will delete.** Under a rule's preview, *查看完整清单* opens every item the clean would remove, with search, Quick Look and Finder links. Unchecking an item keeps it: the rule's size, the selected total and the confirmation all leave it out, and it is kept even when another selected rule covers the folder it is in.
- **Moving files to the Trash can be undone.** After Large Files, Duplicate Files, Similar Photos, Space Analyzer or the Uninstaller moves something to the Trash, the message offers *撤销* and *在废纸篓中显示*, and stays until you close it. *撤销* puts every item back where it was, never over a file that has taken its place since, and lists the files again; the message says which items could not be put back. Items the privileged helper removed for the Uninstaller are deleted outright and cannot be put back.
- **Result lists work from the keyboard.** In Large Files, Duplicate Files, Similar Photos, Space Analyzer, the Uninstaller's leftovers and Startup Items, ↑ and ↓ move a highlight through the list, Space previews the highlighted file (the file under the pointer when nothing is highlighted), Return checks or unchecks it and Esc clears the highlight. In Space Analyzer, Return and → open a folder and ← goes back up; in Similar Photos, ← and → move between photos too. While Quick Look is open, the preview follows the highlight. Clicking a row moves the highlight there. Startup Items has no Return action, so a key press never turns an item on or off.
- **Cleaning shows its progress and can be stopped.** The Smart Scan bottom bar shows how many items are done and how much space is freed, and *停止清理* stops before the next item. The summary says the clean was stopped and how many items were not touched. A clean that finishes while you are on another page is shown the next time you open Smart Scan.

### Changed
- **Larger, lighter menu bar readings.** The CPU, memory and network numbers in the menu bar are now 12 pt medium instead of 10.5 pt semibold (11 pt in compact mode), with lighter labels, and are centered in the menu bar's real height, including on Macs with a notch.
- **Similar Photos says it does not scan the Photos library.** The start page and the empty result explain that only image files in folders are compared, not photos in the *照片* app's library, which is skipped.
- **The Uninstaller lists apps at once.** It used to wait until it had measured the size of every app, which took a long time with large apps such as Xcode. Apps now appear right away and each size fills in once it is measured. The list can be sorted by name (the default) or by size, and the confirmation leaves the total out until the app's size is known.
- **Cleaning a trashed app's leftovers asks first in the main window too.** *清理残留…* opens a confirmation with the number of items and their size, as the menu bar already did.
- **The Uninstaller's empty list says why.** With no third-party apps it explains that Apple's own apps are not listed; with no search match it names the search text.
- **The menu bar preview in Settings shows this Mac's readings.** It used to show fixed sample numbers (18%, 54%, ↑ 12 K/s); it now samples CPU, memory and network every two seconds while Settings is open.
- **Plainer wording.** Settings, Startup Items and the Uninstaller no longer show *Full Disk Access*, *Privileged Helper*, *LaunchAgents*, *.plist* or *沙盒容器*. The Startup Items confirmation now says the item stops at once and its file can be restored from the Trash.
- **The sidebar is on every page, including the overview.** The home screen used to be a narrow panel without the sidebar that slid a tool drawer open, while every tool page had a sidebar; now the overview (*概览*) is a page in the main window like the others, with disk space, the Smart Scan button, all tools and quick scans. The compact window mode and its window animation are gone. The sidebar hides and shows with ⌃⌘S on every page.
- **Back goes to the previous page.** Every page has the same header with a back button, and ⌘[ (*导航 → 返回上一页*) does the same; it used to always return home. Smart Scan's own top bar and the summary page without a header now use that header too, and a running scan has a *停止扫描* button there.
- **One type scale.** Text uses six levels from the new `DesignKit` module instead of about a dozen hard-coded sizes, in the main window and the menu bar popover alike.
- **Tools no longer scan as soon as you open them.** Large Files, Duplicate Files, Similar Photos and Space Analyzer first show which folders they will read, that macOS may ask for access to them, and a *开始扫描* button. Changing the size threshold before the first scan no longer starts one.
- **Large Files warns about selected files the filter hides.** With a category filter on, a bar says how many selected files are in other categories and will be moved to the Trash too, with a button to show them; the confirmation says so as well.
- **The home screen no longer calls scanning read-only and "never touching documents".** It now reads *扫描不改动文件 · 删除前都会先问你*.
- **One name for each tool and action.** The sidebar, home grid, page titles, menus and menu bar now all say *应用卸载*, *隐私设备守护*, *开机启动项* and *设置与权限*; deselecting is always *取消选择*, restoring the suggested selection is always *智能推荐*, and scanning again is always *重新扫描*. The menu bar's *打开主程序 · 深度体检* is now *打开 MacBreeze*.
- **Page subtitles say what a tool does for you** instead of how it works (no more CoreMediaIO, dHash or SHA-256 in the interface). The architecture card at the bottom of *设置与权限* now shows the version, with links to the website and to report a problem.
- **Buttons follow your accent color.** Primary buttons and the home *开始扫描* button use the accent color from System Settings instead of a fixed blue, and every button looks disabled when it is. Each tool's color is defined once, so the sidebar and the home grid always agree.
- **Keyboard shortcuts for every tool.** ⌘2 to ⌘9 open the eight tools in sidebar order, and the sidebar toggles with ⌃⌘S, as in other Mac apps.
- **Clicking a Smart Scan row selects it**, as in the other tools; the chevron on the right opens its details. Rules that found nothing fold into one *另有 N 项很干净* line after the scan.
- **Large Files can scan a folder you pick**, like Duplicate Files and Similar Photos.
- **Warnings and errors stay until you close them**, and long messages are no longer cut off after two lines. Success messages stay for 8 seconds.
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

### Fixed
- **Similar Photos no longer hangs or crashes on large folders.** After analyzing tens of thousands of images (for example a folder with code projects), the scan stopped at 100% and the app ran out of memory: grouping compared every pair of photos, kept every matching pair, and linked photos one to the next until thousands sat in one group, whose thumbnails then all loaded at once. Photos with the same hash are now compared once, each group is measured against its first photo so groups cannot chain, nothing is kept per pair, and the grouping stops when the scan is cancelled. Solid-color, blank and fully transparent images are left out, since they all hash alike without looking alike. Thumbnail rows only load the photos in view.
- **Counts in the Chinese interface are in Chinese again.** Text with a count, such as the Smart Scan summary's *1 项* and *1 个文件没能删除*, showed in English ("1 items", "1 files could not be deleted") on a Mac that lists English after Chinese, because macOS took the plural table from `en.lproj` when `zh-Hans.lproj` had none. `zh-Hans.lproj` now has its own, and `scripts/check-strings.sh` fails when one language is missing a table the others have.
- **The freed space counts folders that could only be partly deleted.** When a cache folder failed part-way (a file in use, or without permission), the files already deleted from it were left out of *释放空间*. They are now counted.
- **The Uninstaller shows each app's own icon.** The app list, the details header and the app's own row used to show the generic app icon; the icon is now read from the app's bundle, with the system icon as a fallback.
- **Startup Items show the icon of the app each item belongs to.** MacBreeze finds the app from the item's program path, its `AssociatedBundleIdentifiers` or its label, and dims the icon when the item is disabled. Items that belong to no app keep the generic badge.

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

[Unreleased]: https://github.com/xmllein/MacBreeze/compare/v0.2.0...HEAD
[0.2.0]: https://github.com/xmllein/MacBreeze/releases/tag/v0.2.0
[0.1.0]: https://github.com/xmllein/MacBreeze/releases/tag/v0.1.0

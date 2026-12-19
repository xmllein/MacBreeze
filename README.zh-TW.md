<div align="center">

<img src="./Apps/MainApp/Resources/AppIcon.png" alt="MacBreeze" width="128" height="128" />

# MacBreeze

**輕量、原生、本機優先的 macOS 系統清理與選單列監控工具。**
純 Swift 撰寫，三程序架構，選單列常駐記憶體約 12–25 MB，關閉主視窗即釋放。

[![CI](https://github.com/xmllein/MacBreeze/actions/workflows/ci.yml/badge.svg)](https://github.com/xmllein/MacBreeze/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/xmllein/MacBreeze)](https://github.com/xmllein/MacBreeze/releases)
[![macOS 13+](https://img.shields.io/badge/macOS-13.0%2B-000000?logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Swift 6](https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white)](https://swift.org)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](./LICENSE)
[![本機優先](https://img.shields.io/badge/Privacy-Local--first-2EA44F)](#隱私與安全)

**[官網](https://xmllein.github.io/MacBreeze/)** · [下載](https://github.com/xmllein/MacBreeze/releases/latest) · [隱私政策](https://xmllein.github.io/MacBreeze/privacy.html)

[English](./README.md) | [简体中文](./README.zh-CN.md) | **繁體中文**

</div>

> 目前 App 介面為簡體中文，英文與繁體中文介面已在規劃中。

---

## 安裝

**Homebrew**

```bash
brew tap xmllein/macbreeze https://github.com/xmllein/MacBreeze
brew install --cask macbreeze
```

**直接下載**：從 [GitHub Releases](https://github.com/xmllein/MacBreeze/releases) 下載 Apple Silicon（`arm64`）或通用（`universal`）版 `.dmg`，拖進「應用程式」檔案夾。

需要 **macOS 13** 或更新版本。以 Apple Developer ID 建置的發行版會簽署並經過公證；未簽署的測試版第一次開啟時，需要到 *系統設定 → 隱私權與安全性* 點「強制打開」。尚未有發行版時，請[從原始碼建置](#從原始碼建置)。

---

## 為什麼選 MacBreeze？

- **刪除前看得到**：每項清理都先掃描、列出明細，再由你勾選確認。大型檔案、重複檔案、相似照片與移除殘留預設移到垃圾桶，可以救回。
- **本機執行，不連網**：沒有帳號、遙測與統計。唯一的網路請求來自你主動點選的「網路測速」。[詳情](#隱私與安全)
- **原生且省資源**：AppKit + SwiftUI，直接呼叫 Mach / BSD / IOKit 介面讀取系統指標，不輪詢子程序。選單列元件常駐約 12–25 MB；主視窗關閉即結束，不佔記憶體。
- **規則公開可改**：垃圾清理規則是一般的 JSON 檔，任何人都能補上新 App 的快取路徑，也能在本機放自訂規則覆寫內建規則。

---

## 功能

| 功能 | 說明 |
| :--- | :--- |
| **智慧掃描** | 依規則掃描系統快取、日誌、垃圾桶、「下載項目」裡的安裝檔、iOS 備份，以及 Xcode、VS Code、微信、Homebrew、瀏覽器等 App 快取。結果依大小排序，「建議清理」預設勾選，「謹慎清理」需手動選擇。 |
| **App 移除** | 列出已安裝的 App，連同偏好設定、快取、容器、啟動代理等殘留一起移到垃圾桶。把 App 拖進垃圾桶後，選單列會提示清理它留下的殘留。 |
| **大型檔案** | 找出 50 MB 以上的檔案並依類型分類，確認後移到垃圾桶。 |
| **重複檔案** | 先比大小，再比首尾 4 KB 抽樣雜湊，最後做完整 SHA-256 驗證；可選擇保留最新、最舊或路徑最短的副本。 |
| **相似照片** | 以離線 64 位元感知雜湊（dHash）將連拍與近似照片分組，並依清晰度建議保留哪一張。可掃描圖片檔案夾或「照片」圖庫；刪除的圖庫照片會移到「最近刪除」相簿。 |
| **磁碟空間分析** | 逐層展開檔案夾樹狀結構，查看空間都用到哪裡，可直接把檔案夾移到垃圾桶。 |
| **開機啟動項目** | 檢視使用者層級與系統層級的啟動代理與守護程式；使用者層級的可以停用或移除。 |
| **隱私裝置守護** | 即時監看相機、麥克風與螢幕錄影的使用情況，並提示可能正在使用的 App。 |
| **網路測速** | 測量延遲、抖動、下載與上傳速度，並保留歷史紀錄。 |
| **選單列監控** | CPU、記憶體壓力、網路流量、磁碟空間、溫度與風扇、高佔用程序；一鍵估算可清理空間、快速測速、釋放記憶體。 |

---

## 隱私與安全

MacBreeze **預設不連網**：

- **沒有帳號、遙測與統計。**
- **掃描與清理都在本機完成**，檔案清單不會離開你的 Mac。
- **唯一的網路請求**：點選「網路測速」時，會連到 `speed.cloudflare.com` 與 `www.apple.com` 測量速度與延遲，不會上傳任何個人資料。
- **設定儲存在本機**的 `~/Library/Preferences/com.macbreeze.*.plist`；自訂清理規則放在 `~/Library/Application Support/MacBreeze/rules/`。

刪除檔案的安全措施：

- 所有刪除都要經過 `PathSafetyGuard` 檢查，拒絕系統檔案夾、使用者個人目錄本身，以及「桌面」「文件」「下載項目」等最上層檔案夾。
- 智慧掃描只刪除規則比對到的內容：只限定副檔名的規則會逐一刪除符合的檔案，排除的子檔案夾會保留。智慧掃描清理的是快取與日誌，刪除後**不經過垃圾桶**；其他功能預設移到垃圾桶。
- 需要 root 權限的操作交給獨立的特權輔助程式（`PrivilegedHelper`），它只接受白名單內的系統快取與診斷日誌路徑，閒置 30 秒自動結束。
  > 特權輔助程式為選用，預設不安裝。在 *設定與權限* 頁面點選「安裝助手」，再到 *系統設定 → 一般 → 登入項目* 允許它；在此之前，「系統診斷日誌」、`/Library` 下的移除殘留與「深度釋放記憶體」會顯示尚未就緒。輔助程式只接受 MacBreeze 自身簽署的 App 連線，並拒絕經過符號連結的路徑（詳見 [SECURITY.md](./SECURITY.md)）。

發現安全問題請依 [SECURITY.md](./SECURITY.md) 私下回報。

---

## 權限

| 權限 | 用途 |
| :--- | :--- |
| **完整磁碟取用權限**（建議開啟） | 掃描 `~/Library` 下受保護的快取與容器等位置。到 *系統設定 → 隱私權與安全性 → 完整磁碟取用權限* 加入 MacBreeze；*設定與權限* 頁面會顯示目前狀態。未開啟時，部分檔案夾會被略過。 |
| **特權輔助程式**（選用） | 清理系統層級快取與診斷日誌、深度釋放記憶體。在 *設定與權限* 頁面點選「安裝助手」，再到 *系統設定 → 一般 → 登入項目* 開啟 MacBreeze（系統可能要求輸入管理者密碼）。 |

---

## 從原始碼建置

需要 macOS 13+ 與 Swift 6（Xcode 16 或對應的 Command Line Tools）。

```bash
# 執行所有單元測試
make test

# 建置並同時啟動選單列元件與主視窗（直接執行 .build 下的二進位檔）
make dev

# 組裝並以 ad-hoc 簽署 dist/MacBreeze.app
make bundle

# 打包發行用的 DMG / ZIP / SHA256SUMS（簽署與公證見 scripts/release.sh 開頭說明）
make dist VERSION=v0.1.0
```

<details>
<summary>專案結構</summary>

```text
MacBreeze/
├── Package.swift                 # SwiftPM 清單（macOS 13+，Swift 6 語言模式）
├── Apps/
│   ├── MainApp/                  # 程序 B：主視窗（App / ViewModels / Views）
│   ├── MenuBarAgent/             # 程序 A：選單列監控（App / Controllers / Views）
│   └── PrivilegedHelper/         # 程序 C：依需求啟動的 root XPC 輔助程式（閒置 30 秒結束）
├── Core/
│   ├── CoreKit/                  # 目錄走訪、路徑安全檢查、位元組格式化、共用設定
│   ├── DesignKit/                # 兩個 App 共用的 SwiftUI 字級
│   └── XPCKit/                   # 特權輔助程式的 XPC 協定與用戶端
├── Modules/                      # 10 個互不相依的功能模組（*Kit），各有單元測試
├── Tests/                        # 依模組劃分的 XCTest
├── assets/macos/                 # 兩個 .app 的 Info.plist
├── scripts/                      # 開發、打包、發行、Homebrew Cask、編譯警告檢查
├── Casks/macbreeze.rb            # Homebrew Cask
└── docs/                         # 架構文件與專案網站（GitHub Pages）
```

架構細節見 [docs/ARCHITECTURE.md](./docs/ARCHITECTURE.md)。

</details>

---

## 更新紀錄

見 [CHANGELOG.md](./CHANGELOG.md)。有想法？歡迎開 [Issue](https://github.com/xmllein/MacBreeze/issues)。

---

## 參與貢獻

- 開發環境、新增清理規則與功能模組：[CONTRIBUTING.md](./CONTRIBUTING.md)
- 社群準則：[CODE_OF_CONDUCT.md](./CODE_OF_CONDUCT.md)
- 私下回報漏洞：[SECURITY.md](./SECURITY.md)

---

## 致謝

架構參考了 [Tencent/lemon-cleaner](https://github.com/Tencent/lemon-cleaner)（多程序隔離與模組化）、[exelban/stats](https://github.com/exelban/stats)（可插拔的指標讀取器）與 [alienator88/Pearcleaner](https://github.com/alienator88/Pearcleaner)（SwiftUI MVVM 與預設安全的刪除策略）。

## 授權條款

[MIT License](./LICENSE)

<div align="center">

<img src="./Apps/MainApp/Resources/AppIcon.png" alt="MacBreeze" width="128" height="128" />

# MacBreeze

**轻量、原生、本地优先的 macOS 系统清理与菜单栏监控工具。**
纯 Swift 编写，三进程架构，菜单栏常驻内存约 12–25 MB，关闭主窗口即释放。

[![CI](https://github.com/xmllein/MacBreeze/actions/workflows/ci.yml/badge.svg)](https://github.com/xmllein/MacBreeze/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/xmllein/MacBreeze)](https://github.com/xmllein/MacBreeze/releases)
[![macOS 13+](https://img.shields.io/badge/macOS-13.0%2B-000000?logo=apple&logoColor=white)](https://www.apple.com/macos/)
[![Swift 6](https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white)](https://swift.org)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](./LICENSE)
[![本地优先](https://img.shields.io/badge/Privacy-Local--first-2EA44F)](#隐私与安全)

**[官网](https://xmllein.github.io/MacBreeze/)** · [下载](https://github.com/xmllein/MacBreeze/releases/latest) · [隐私政策](https://xmllein.github.io/MacBreeze/privacy.html)

[English](./README.md) | **简体中文** | [繁體中文](./README.zh-TW.md)

</div>

---

## 安装

**Homebrew**

```bash
brew tap xmllein/macbreeze https://github.com/xmllein/MacBreeze
brew install --cask macbreeze
```

**直接下载**：从 [GitHub Releases](https://github.com/xmllein/MacBreeze/releases) 下载 Apple Silicon（`arm64`）或通用（`universal`）版 `.dmg`，拖入“应用程序”文件夹。

需要 **macOS 13** 或更高版本。配置了 Apple Developer ID 的发布包会签名并公证；未签名的测试包首次打开时，需要在 *系统设置 → 隐私与安全性* 中点“仍要打开”。还没有发布版本时，请[从源码构建](#从源码构建)。

---

## 为什么选 MacBreeze？

- **删除前看得见**：每项清理先扫描、再列出明细，由你勾选确认。大文件、重复文件、相似照片、卸载残留默认移到废纸篓，可以找回。
- **本地运行，不联网**：没有账号、遥测和统计。唯一的网络请求来自你主动点击的“网络测速”。[详情](#隐私与安全)
- **原生且省资源**：AppKit + SwiftUI，直接调用 Mach / BSD / IOKit 接口采集系统指标，不轮询子进程。菜单栏组件常驻约 12–25 MB；主窗口关闭即退出，不占内存。
- **规则开放可改**：垃圾清理规则是普通 JSON 文件，任何人都能补充新应用的缓存路径，也能在本机放自定义规则覆盖内置规则。

---

## 功能

| 功能 | 说明 |
| :--- | :--- |
| **智能扫描** | 按规则扫描系统缓存、日志、废纸篓、下载目录安装包、iOS 备份，以及 Xcode、VS Code、微信、Homebrew、浏览器等应用缓存。扫描结果按大小排序，“建议清理”默认勾选，“谨慎清理”需要手动选择。 |
| **应用卸载** | 列出已安装应用，连同偏好设置、缓存、容器、启动代理等残留一并移到废纸篓。把应用拖进废纸篓后，菜单栏会提示清理它留下的残留。 |
| **大文件** | 查找 50 MB 以上的文件，按类型分类，确认后移到废纸篓。 |
| **重复文件** | 先比大小，再比首尾 4 KB 抽样哈希，最后做完整 SHA-256 校验；可选择保留最新、最早或路径最短的副本。 |
| **相似照片** | 离线 64 位感知哈希（dHash）分组连拍和近似照片，并按清晰度推荐保留的那张。可扫描图片文件夹或「照片」图库；删除的图库照片会移到「最近删除」相簿。 |
| **磁盘空间分析** | 逐层展开目录树，查看空间都去了哪里，可直接把文件夹移到废纸篓。 |
| **开机启动项** | 查看用户级与系统级启动代理和守护进程；用户级的可以停用或移除。 |
| **隐私设备守护** | 实时监测摄像头、麦克风和屏幕录制的占用，并提示可能正在使用的应用。 |
| **网络测速** | 测试延迟、抖动、下载和上传速度，并保留历史记录。 |
| **菜单栏监控** | CPU、内存压力、网络速率、磁盘空间、温度与风扇、高占用进程；一键估算可清理空间、快速测速、释放内存。 |

---

## 隐私与安全

MacBreeze **默认不联网**：

- **没有账号、遥测和统计。**
- **扫描和清理都在本机完成**，文件列表不会离开你的 Mac。
- **唯一的网络请求**：你点击“网络测速”时，连接 `speed.cloudflare.com` 和 `www.apple.com` 测量速度和延迟，不会上传任何个人数据。
- **设置保存在本机**的 `~/Library/Preferences/com.macbreeze.*.plist`；自定义清理规则放在 `~/Library/Application Support/MacBreeze/rules/`。

删除文件的安全措施：

- 所有删除都要经过 `PathSafetyGuard` 检查，拒绝系统目录、用户主目录本身，以及“桌面”“文稿”“下载”等顶层文件夹。
- 智能扫描只删除规则命中的内容：只限定扩展名的规则逐个删除匹配文件，排除的子目录会保留。智能扫描清理的是缓存和日志，删除后**不进废纸篓**；其他功能默认移到废纸篓。
- 需要 root 权限的操作交给独立的特权助手（`PrivilegedHelper`），它只接受白名单内的系统缓存和诊断日志路径，空闲 30 秒自动退出。
  > 特权助手是可选的，默认不安装。在 *设置与权限* 页面点击“安装助手”，再到 *系统设置 → 通用 → 登录项* 中允许它；在此之前，“系统诊断日志”、`/Library` 下的卸载残留和“深度释放内存”会显示未就绪。助手只接受 MacBreeze 自身签名的应用连接，并拒绝经过符号链接的路径（详见 [SECURITY.md](./SECURITY.md)）。

发现安全问题请按 [SECURITY.md](./SECURITY.md) 私下报告。

---

## 权限

| 权限 | 用途 |
| :--- | :--- |
| **完全磁盘访问权限**（建议开启） | 扫描 `~/Library` 下受保护的缓存和容器等位置。在 *系统设置 → 隐私与安全性 → 完全磁盘访问权限* 中添加 MacBreeze；*设置与权限* 页面会显示当前状态。未开启时，部分目录会被跳过。 |
| **特权助手**（可选） | 清理系统级缓存与诊断日志、深度释放内存。在 *设置与权限* 页面点击“安装助手”，再到 *系统设置 → 通用 → 登录项* 中打开 MacBreeze（系统可能要求输入管理员密码）。 |

---

## 从源码构建

需要 macOS 13+ 和 Swift 6（Xcode 16 或对应的 Command Line Tools）。

```bash
# 运行全部单元测试
make test

# 构建并同时启动菜单栏组件和主窗口（直接运行 .build 下的二进制）
make dev

# 组装并 ad-hoc 签名 dist/MacBreeze.app
make bundle

# 打包发布用的 DMG / ZIP / SHA256SUMS（签名和公证见 scripts/release.sh 顶部说明）
make dist VERSION=v0.1.0
```

<details>
<summary>项目结构</summary>

```text
MacBreeze/
├── Package.swift                 # SwiftPM 清单（macOS 13+，Swift 6 语言模式）
├── Apps/
│   ├── MainApp/                  # 进程 B：主窗口（App / ViewModels / Views）
│   ├── MenuBarAgent/             # 进程 A：菜单栏监控（App / Controllers / Views）
│   └── PrivilegedHelper/         # 进程 C：按需启动的 root XPC 助手（空闲 30 秒退出）
├── Core/
│   ├── CoreKit/                  # 目录遍历、路径安全检查、字节格式化、共享设置
│   ├── DesignKit/                # 两个应用共用的 SwiftUI 字号层级
│   └── XPCKit/                   # 特权助手的 XPC 协议与客户端
├── Modules/                      # 10 个互不依赖的功能模块（*Kit），各自有单元测试
├── Tests/                        # 按模块划分的 XCTest
├── assets/macos/                 # 两个 .app 的 Info.plist
├── scripts/                      # 开发、打包、发布、Homebrew Cask、编译警告检查
├── Casks/macbreeze.rb            # Homebrew Cask
└── docs/                         # 架构文档与项目官网（GitHub Pages）
```

架构细节见 [docs/ARCHITECTURE.md](./docs/ARCHITECTURE.md)。

</details>

---

## 更新记录

见 [CHANGELOG.md](./CHANGELOG.md)。有想法？欢迎提 [Issue](https://github.com/xmllein/MacBreeze/issues)。

---

## 参与贡献

- 开发环境、新增清理规则与功能模块：[CONTRIBUTING.md](./CONTRIBUTING.md)
- 社区准则：[CODE_OF_CONDUCT.md](./CODE_OF_CONDUCT.md)
- 私下报告漏洞：[SECURITY.md](./SECURITY.md)

---

## 致谢

架构参考了 [Tencent/lemon-cleaner](https://github.com/Tencent/lemon-cleaner)（多进程隔离与模块化）、[exelban/stats](https://github.com/exelban/stats)（可插拔的指标读取器）和 [alienator88/Pearcleaner](https://github.com/alienator88/Pearcleaner)（SwiftUI MVVM 与默认安全的删除策略）。

## 许可证

[MIT License](./LICENSE)

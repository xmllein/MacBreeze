import AppKit
import CoreKit
import Darwin
import ImageIO
import QuickLookUI
import SwiftUI

enum AppIconLoader {
    /// Decodes a downsampled 264px (132pt @2x) thumbnail for the Hero emblem without retaining
    /// full-resolution PNG/ImageIO caches in memory.
    @MainActor
    static let heroIconImage: NSImage? = {
        let resources = ResourceBundleLocator.packagedBundle(named: "MacBreeze_MainApp") ?? .module
        guard let url = resources.url(forResource: "AppIcon", withExtension: "png") as CFURL?,
              let source = CGImageSourceCreateWithURL(url, [kCGImageSourceShouldCache: false] as CFDictionary)
        else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 264,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: 132, height: 132))
    }()
}

@MainActor
final class MainAppDelegate: NSObject, NSApplicationDelegate {
    private static let mainBundleID = "com.macbreeze.main"
    private static let activateWindowNotification = Notification.Name("com.macbreeze.activateMainWindow")
    static let deepLinkNotification = Notification.Name("com.macbreeze.internalDeepLink")
    private static let lockFileName = "com.macbreeze.main.lock"

    static var pendingInitialRoute: String?

    private var instanceLockFD: Int32 = -1
    private var activateObserver: NSObjectProtocol?
    private var keyMonitor: Any?

    func applicationWillFinishLaunching(_ notification: Notification) {
        let initialRoute = Self.parseRouteArgument()
        Self.pendingInitialRoute = initialRoute

        if !acquireSingleInstanceLock() || Self.findOtherRunningInstance() != nil {
            activateExistingInstance(route: initialRoute)
            NSApp.terminate(nil)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false

        // When packaged as an .app bundle, macOS loads AppIcon.icns via CFBundleIconFile
        // without keeping a duplicate CGImage backing store in-process.
        if Bundle.main.bundleURL.pathExtension != "app", let icon = AppIconLoader.heroIconImage {
            NSApp.applicationIconImage = icon
        }

        activateObserver = DistributedNotificationCenter.default().addObserver(
            forName: Self.activateWindowNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            let route = note.object as? String
            Task { @MainActor [weak self] in
                self?.bringMainWindowToFront()
                if let route, !route.isEmpty {
                    NotificationCenter.default.post(name: Self.deepLinkNotification, object: route)
                }
            }
        }

        installKeyMonitor()
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        bringMainWindowToFront()
        return !flag && NSApp.windows.isEmpty
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let observer = activateObserver {
            DistributedNotificationCenter.default().removeObserver(observer)
            activateObserver = nil
        }
        if let monitor = keyMonitor {
            NSEvent.removeMonitor(monitor)
            keyMonitor = nil
        }
        releaseSingleInstanceLock()
    }

    // MARK: - Quick Look Responder Chain

    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        true
    }

    override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        guard let panel else { return }
        MainActor.assumeIsolated {
            QuickLookCoordinator.shared.attach(to: panel)
        }
    }

    override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        guard let panel else { return }
        MainActor.assumeIsolated {
            QuickLookCoordinator.shared.detach(from: panel)
        }
    }

    private func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Arrow keys carry the function and numeric-pad flags; they are not modifiers here.
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                .subtracting([.function, .numericPad, .capsLock])
            guard flags.isEmpty else { return event }

            // Avoid hijacking keyboard input while typing in any TextField / NSTextView.
            if let responder = NSApp.keyWindow?.firstResponder,
               responder is NSTextView || responder is NSTextField
            {
                return event
            }

            if event.keyCode == 49 { // Space -> toggle Quick Look for the highlighted or hovered file
                if QuickLookCoordinator.shared.toggleActivePreview() {
                    return nil
                }
            } else if event.keyCode == 53 { // Escape -> close Quick Look if open
                if QuickLookCoordinator.shared.closeIfVisible() {
                    return nil
                }
            }

            // Arrow keys, Return and Esc move through the page's result list, but not while a
            // sheet or alert is in front: those keys belong to it then.
            if let window = NSApp.keyWindow, window.sheetParent == nil, window.attachedSheet == nil,
               ListKeyboardNavigator.shared.handleKeyDown(keyCode: event.keyCode)
            {
                return nil
            }
            return event
        }
    }

    private static func parseRouteArgument() -> String? {
        let args = CommandLine.arguments
        guard let idx = args.firstIndex(of: "--route"), idx + 1 < args.count else {
            return nil
        }
        let value = args[idx + 1].trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    /// Critical for zero idle memory: when the user closes the main window, terminate MainApp completely.
    /// MenuBarAgent stays alive independently at ~15MB.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    private func bringMainWindowToFront() {
        NSApp.unhide(nil)
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { $0.canBecomeMain }) ?? NSApp.windows.first {
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            window.makeKeyAndOrderFront(nil)
        }
    }

    private func activateExistingInstance(route: String? = nil) {
        if let existing = Self.findOtherRunningInstance() {
            existing.unhide()
            existing.activate(options: [.activateIgnoringOtherApps])
        }
        DistributedNotificationCenter.default().postNotificationName(
            Self.activateWindowNotification,
            object: route,
            userInfo: nil,
            deliverImmediately: true
        )
    }

    private static func findOtherRunningInstance() -> NSRunningApplication? {
        let currentPID = ProcessInfo.processInfo.processIdentifier
        return NSWorkspace.shared.runningApplications.first { app in
            guard app.processIdentifier != currentPID, !app.isTerminated else {
                return false
            }
            if app.bundleIdentifier == mainBundleID {
                return true
            }
            let exeName = app.executableURL?.lastPathComponent
            return exeName == "MainApp" || exeName == "MacBreeze"
        }
    }

    private func acquireSingleInstanceLock() -> Bool {
        let lockURL = FileManager.default.temporaryDirectory.appendingPathComponent(Self.lockFileName)
        let fd = open(lockURL.path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
        guard fd >= 0 else {
            return true
        }
        if flock(fd, LOCK_EX | LOCK_NB) == 0 {
            instanceLockFD = fd
            return true
        }
        close(fd)
        return false
    }

    private func releaseSingleInstanceLock() {
        if instanceLockFD >= 0 {
            flock(instanceLockFD, LOCK_UN)
            close(instanceLockFD)
            instanceLockFD = -1
        }
    }
}

@main
struct MacBreezeApp: App {
    @NSApplicationDelegateAdaptor(MainAppDelegate.self) var appDelegate
    @StateObject private var viewModel = MainViewModel()

    /// The tools behind ⌘2 to ⌘9, in sidebar order. The sidebar shows the same shortcuts.
    static let toolShortcuts: [(id: String, title: String)] = [
        ("large_file", String(localized: "大文件清理")),
        ("duplicate_file", String(localized: "重复文件清理")),
        ("similar_photo", String(localized: "相似照片清理")),
        ("space_analyze", String(localized: "磁盘空间分析")),
        ("uninstaller", String(localized: "应用卸载")),
        ("startup", String(localized: "开机启动项")),
        ("privacy", String(localized: "隐私设备守护")),
        ("network_speed", String(localized: "网络测速")),
    ]

    var body: some Scene {
        Window("MacBreeze", id: "main") {
            RootContainerView(viewModel: viewModel)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 960, height: 620)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appSettings) {
                Button("设置与权限…") {
                    _ = viewModel.openFeature(id: "settings")
                }
                .keyboardShortcut(",", modifiers: .command)
            }
            CommandMenu("导航") {
                Button("返回上一页") {
                    viewModel.goBack()
                }
                .keyboardShortcut("[", modifiers: .command)
                .disabled(!viewModel.canGoBack)

                Divider()

                Button("概览") {
                    viewModel.returnHomeKeepingSession()
                }
                .keyboardShortcut("0", modifiers: .command)

                Button("智能扫描") {
                    viewModel.openSmartScan()
                }
                .keyboardShortcut("1", modifiers: .command)

                Divider()

                // Same order as the sidebar, ⌘2 to ⌘9.
                ForEach(Array(Self.toolShortcuts.enumerated()), id: \.offset) { index, tool in
                    Button(tool.title) {
                        _ = viewModel.openFeature(id: tool.id)
                    }
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 2))), modifiers: .command)
                }

                Button("硬件信息") {
                    _ = viewModel.openFeature(id: "hardware")
                }

                Divider()

                Button(viewModel.isSidebarExpanded ? "隐藏边栏" : "显示边栏") {
                    viewModel.isSidebarExpanded.toggle()
                }
                .keyboardShortcut("s", modifiers: [.command, .control])
            }
        }
    }
}

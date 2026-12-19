import AppKit
import SwiftUI

/// Retains per-module ViewModels for the lifetime of the open MainApp window so switching
/// between tools in the sidebar preserves scan results without redundant disk rescans.
/// When the window closes, MainApp terminates completely (0 MB idle memory).
@MainActor
final class ModuleViewModelStore: ObservableObject {
    let uninstaller = UninstallerViewModel()
    let spaceAnalyzer = SpaceAnalyzerViewModel()
    let largeFiles = LargeFileCleanerViewModel()
    let startupManager = StartupManagerViewModel()
    let duplicateFiles = DuplicateFileViewModel()
    let similarPhotos = SimilarPhotoViewModel()
    let privacyGuard = PrivacyGuardViewModel()
    let networkSpeed = NetworkSpeedTestViewModel()
    let hardware = HardwareInfoViewModel()
}

/// Size limits of the main window: room for the sidebar and a tool page side by side.
enum MainWindowLayout {
    static let minWidth: CGFloat = 800
    static let minHeight: CGFloat = 560
}

/// The main window: a sidebar that stays on every page, including the overview, and the page
/// itself on the right. The sidebar can be hidden with ⌃⌘S; a back button and ⌘[ return to
/// the previous page.
struct RootContainerView: View {
    @ObservedObject var viewModel: MainViewModel
    @StateObject private var moduleStore = ModuleViewModelStore()
    @State private var showOnboarding = false

    private var showSidebar: Bool {
        viewModel.isSidebarExpanded
    }

    private var sidebarToggleClosure: @MainActor @Sendable () -> Void {
        let vm = viewModel
        return { @MainActor in
            withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                vm.isSidebarExpanded.toggle()
            }
        }
    }

    private var goBackClosure: (@MainActor @Sendable () -> Void)? {
        guard viewModel.canGoBack else { return nil }
        let vm = viewModel
        return { @MainActor in
            vm.goBack()
        }
    }

    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
                .ignoresSafeArea()

            HStack(spacing: 0) {
                if showSidebar {
                    AppSidebarView(viewModel: viewModel, moduleStore: moduleStore)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                    Rectangle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(width: 1)
                        .transition(.opacity)
                }

                detailContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .environment(\.isSidebarVisible, showSidebar)
                    .environment(\.toggleSidebarAction, sidebarToggleClosure)
                    .environment(\.goBackAction, goBackClosure)
            }
            .clipped()
        }
        .frame(minWidth: MainWindowLayout.minWidth, minHeight: MainWindowLayout.minHeight)
        .animation(.easeInOut(duration: 0.22), value: screenKey)
        .animation(.spring(response: 0.28, dampingFraction: 0.88), value: showSidebar)
        .onAppear {
            if let initial = MainAppDelegate.pendingInitialRoute {
                MainAppDelegate.pendingInitialRoute = nil
                viewModel.handleDeepLink(route: initial)
            } else if !OnboardingSheet.isCompleted {
                // Not when opened from the menu bar for a specific tool: the user came for that tool.
                showOnboarding = true
            }
        }
        .sheet(isPresented: $showOnboarding, onDismiss: { OnboardingSheet.markCompleted() }) {
            OnboardingSheet(viewModel: viewModel, onFinish: {
                OnboardingSheet.markCompleted()
                showOnboarding = false
            })
        }
        .onReceive(NotificationCenter.default.publisher(for: MainAppDelegate.deepLinkNotification)) { note in
            if let route = note.object as? String, !route.isEmpty {
                viewModel.handleDeepLink(route: route)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // Free space shown in the sidebar and on the overview changes outside the app too
            // (emptying the Trash in Finder, a large download), and the menu bar monitor may
            // have been started or quit from the menu bar.
            viewModel.refreshQuickHealth()
            viewModel.refreshMenuBarAgentStatus()
        }
        .onChange(of: screenKey) { _ in
            // Clear stale Quick Look hover target when switching screens
            QuickLookCoordinator.shared.activePreviewPath = nil
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        switch viewModel.screen {
        case .home:
            HomeView(viewModel: viewModel)
                .transition(.opacity)
        case .scanning, .results:
            ScanResultView(viewModel: viewModel)
                .transition(.opacity)
        case .cleaned(let summary):
            CleanCompleteView(
                summary: summary,
                onDone: { viewModel.returnHomeKeepingSession() },
                onRescan: { viewModel.startScan(category: viewModel.activeScanCategory) },
                onOpenSettings: { _ = viewModel.openFeature(id: "settings") }
            )
            .transition(.opacity)
        case .uninstaller:
            UninstallerView(viewModel: moduleStore.uninstaller)
                .transition(.opacity)
        case .spaceAnalyzer:
            SpaceAnalyzerView(viewModel: moduleStore.spaceAnalyzer)
                .transition(.opacity)
        case .largeFiles:
            LargeFileCleanerView(viewModel: moduleStore.largeFiles)
                .transition(.opacity)
        case .startupManager:
            StartupManagerView(viewModel: moduleStore.startupManager)
                .transition(.opacity)
        case .duplicateFiles:
            DuplicateFileView(viewModel: moduleStore.duplicateFiles)
                .transition(.opacity)
        case .similarPhotos:
            SimilarPhotoView(viewModel: moduleStore.similarPhotos)
                .transition(.opacity)
        case .privacyGuard:
            PrivacyGuardView(viewModel: moduleStore.privacyGuard)
                .transition(.opacity)
        case .networkSpeed:
            NetworkSpeedTestView(viewModel: moduleStore.networkSpeed)
                .transition(.opacity)
        case .hardware:
            HardwareInfoView(
                viewModel: moduleStore.hardware,
                onOpenFeature: { _ = viewModel.openFeature(id: $0) }
            )
            .transition(.opacity)
        case .settings:
            SettingsView(mainViewModel: viewModel)
                .transition(.opacity)
        }
    }

    private var screenKey: Int {
        switch viewModel.screen {
        case .home: return 0
        case .scanning: return 1
        case .results: return 2
        case .cleaned: return 3
        case .uninstaller: return 4
        case .spaceAnalyzer: return 5
        case .largeFiles: return 6
        case .startupManager: return 7
        case .duplicateFiles: return 8
        case .similarPhotos: return 9
        case .privacyGuard: return 10
        case .networkSpeed: return 11
        case .settings: return 12
        case .hardware: return 13
        }
    }
}

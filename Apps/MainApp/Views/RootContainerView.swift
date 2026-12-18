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
}

struct RootContainerView: View {
    @ObservedObject var viewModel: MainViewModel
    @StateObject private var moduleStore = ModuleViewModelStore()
    @StateObject private var windowAnimator = MainWindowAnimator()

    private var isHome: Bool {
        if case .home = viewModel.screen { return true }
        return false
    }

    private var isCompactHome: Bool {
        isHome && !viewModel.isExpandedToolbox
    }

    private var showSidebar: Bool {
        !isHome && viewModel.isSidebarExpanded
    }

    private var sidebarToggleClosure: (@MainActor @Sendable () -> Void)? {
        guard !isHome else { return nil }
        let vm = viewModel
        return { @MainActor in
            withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                vm.isSidebarExpanded.toggle()
            }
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
            }
            .clipped()
        }
        .background(
            MainWindowAccessor { window in
                windowAnimator.attach(window: window, isCompact: isCompactHome)
            }
        )
        .frame(
            minWidth: windowAnimator.swiftUIMinWidth,
            maxWidth: windowAnimator.swiftUIMaxWidth,
            minHeight: HomeLayout.minHeight,
            maxHeight: .infinity
        )
        .animation(.easeInOut(duration: 0.22), value: screenKey)
        .animation(.spring(response: 0.28, dampingFraction: 0.88), value: showSidebar)
        .onChange(of: isCompactHome) { compact in
            windowAnimator.setCompact(compact, animated: true)
        }
        .onAppear {
            if let initial = MainAppDelegate.pendingInitialRoute {
                MainAppDelegate.pendingInitialRoute = nil
                viewModel.handleDeepLink(route: initial)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: MainAppDelegate.deepLinkNotification)) { note in
            if let route = note.object as? String, !route.isEmpty {
                viewModel.handleDeepLink(route: route)
            }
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
            HomeView(viewModel: viewModel, windowAnimator: windowAnimator)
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
            UninstallerView(viewModel: moduleStore.uninstaller, onBack: { viewModel.returnHomeKeepingSession() })
                .transition(.opacity)
        case .spaceAnalyzer:
            SpaceAnalyzerView(viewModel: moduleStore.spaceAnalyzer, onBack: { viewModel.returnHomeKeepingSession() })
                .transition(.opacity)
        case .largeFiles:
            LargeFileCleanerView(viewModel: moduleStore.largeFiles, onBack: { viewModel.returnHomeKeepingSession() })
                .transition(.opacity)
        case .startupManager:
            StartupManagerView(viewModel: moduleStore.startupManager, onBack: { viewModel.returnHomeKeepingSession() })
                .transition(.opacity)
        case .duplicateFiles:
            DuplicateFileView(viewModel: moduleStore.duplicateFiles, onBack: { viewModel.returnHomeKeepingSession() })
                .transition(.opacity)
        case .similarPhotos:
            SimilarPhotoView(viewModel: moduleStore.similarPhotos, onBack: { viewModel.returnHomeKeepingSession() })
                .transition(.opacity)
        case .privacyGuard:
            PrivacyGuardView(viewModel: moduleStore.privacyGuard, onBack: { viewModel.returnHomeKeepingSession() })
                .transition(.opacity)
        case .networkSpeed:
            NetworkSpeedTestView(viewModel: moduleStore.networkSpeed, onBack: { viewModel.returnHomeKeepingSession() })
                .transition(.opacity)
        case .settings:
            SettingsView(mainViewModel: viewModel, onBack: { viewModel.returnHomeKeepingSession() })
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
        }
    }
}

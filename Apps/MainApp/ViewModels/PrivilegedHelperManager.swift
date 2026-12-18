import Foundation
import ServiceManagement

/// Registers the root helper with launchd through `SMAppService` (macOS 13+).
///
/// The launchd plist is bundled at `Contents/Library/LaunchDaemons/com.macbreeze.helper.plist`
/// and points at `Contents/Library/LaunchServices/com.macbreeze.helper` (see `scripts/build_app.sh`).
/// After `register()`, macOS asks the user to allow it in System Settings → General → Login Items;
/// until then the status is `.requiresApproval` and launchd will not start the helper.
@MainActor
final class PrivilegedHelperManager: ObservableObject {
    enum State: Equatable {
        /// Running outside a packaged `.app` (e.g. `swift run`), or the plist is missing.
        case notBundled
        case notRegistered
        case requiresApproval
        case enabled
        case failed(String)
    }

    static let plistName = "com.macbreeze.helper.plist"

    @Published private(set) var state: State = .notRegistered

    private var service: SMAppService { SMAppService.daemon(plistName: Self.plistName) }

    private var isBundled: Bool {
        let bundle = Bundle.main.bundleURL
        let plist = bundle.appendingPathComponent("Contents/Library/LaunchDaemons/\(Self.plistName)")
        return bundle.pathExtension == "app" && FileManager.default.fileExists(atPath: plist.path)
    }

    init() {
        refresh()
    }

    func refresh() {
        guard isBundled else {
            state = .notBundled
            return
        }
        switch service.status {
        case .enabled: state = .enabled
        case .requiresApproval: state = .requiresApproval
        case .notRegistered: state = .notRegistered
        case .notFound: state = .notBundled
        @unknown default: state = .notRegistered
        }
    }

    /// Registers the daemon. The first call usually ends in `.requiresApproval`.
    func register() {
        guard isBundled else {
            state = .notBundled
            return
        }
        do {
            try service.register()
            refresh()
        } catch {
            refresh()
            if state != .requiresApproval && state != .enabled {
                state = .failed(error.localizedDescription)
            }
        }
    }

    func unregister() {
        guard isBundled else { return }
        do {
            try service.unregister()
            refresh()
        } catch {
            refresh()
            if state != .notRegistered {
                state = .failed(error.localizedDescription)
            }
        }
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}

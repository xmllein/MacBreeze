import CoreKit
import Darwin
import Foundation

/// Ultra-low-overhead Trash watcher powered by kqueue (`DispatchSourceFileSystemObject`).
/// Consumes 0% CPU while idle and triggers leftover detection whenever an `.app` is moved to `~/.Trash`.
public final class TrashAppWatcher: @unchecked Sendable {
    public let trashDirectory: String
    public let leftoverScanner: AppLeftoverScanner
    private let queue = DispatchQueue(label: "com.macbreeze.trash-watcher", qos: .utility)

    private var fileDescriptor: Int32 = -1
    private var source: DispatchSourceFileSystemObject?
    private var debounceWorkItem: DispatchWorkItem?
    private var knownTrashedApps: Set<String> = []
    private var onLeftoversDetected: (@Sendable (TrashedAppAlert) -> Void)?

    public init(
        trashDirectory: String = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".Trash").path,
        leftoverScanner: AppLeftoverScanner = AppLeftoverScanner()
    ) {
        self.trashDirectory = trashDirectory
        self.leftoverScanner = leftoverScanner
    }

    deinit {
        stop()
    }

    /// Starts watching `~/.Trash` for newly trashed `.app` bundles.
    public func start(onLeftoversDetected: @escaping @Sendable (TrashedAppAlert) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            self.stopOnQueue()
            self.onLeftoversDetected = onLeftoversDetected
            self.knownTrashedApps = self.currentTrashedAppNames()

            let fd = open(self.trashDirectory, O_EVTONLY)
            guard fd >= 0 else { return }
            self.fileDescriptor = fd

            let src = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd,
                eventMask: [.write, .extend, .rename],
                queue: self.queue
            )
            src.setEventHandler { [weak self] in
                self?.scheduleCheckOnQueue()
            }
            src.setCancelHandler {
                close(fd)
            }
            self.source = src
            src.resume()
        }
    }

    public func stop() {
        queue.sync {
            stopOnQueue()
        }
    }

    /// Scans `.app` bundles already sitting in `~/.Trash` and returns alerts for any that still have leftovers.
    public func scanExistingTrashedApps() -> [TrashedAppAlert] {
        let names = currentTrashedAppNames()
        var alerts: [TrashedAppAlert] = []
        for name in names.sorted() {
            let fullPath = (trashDirectory as NSString).appendingPathComponent(name)
            if let alert = inspectTrashedApp(at: fullPath) {
                alerts.append(alert)
            }
        }
        return alerts
    }

    private func stopOnQueue() {
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        if let src = source {
            src.cancel()
            source = nil
        } else if fileDescriptor >= 0 {
            close(fileDescriptor)
        }
        fileDescriptor = -1
        onLeftoversDetected = nil
    }

    private func scheduleCheckOnQueue() {
        debounceWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.diffTrashOnQueue()
        }
        debounceWorkItem = work
        queue.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    private func diffTrashOnQueue() {
        let current = currentTrashedAppNames()
        let newlyAdded = current.subtracting(knownTrashedApps)
        knownTrashedApps = current

        guard !newlyAdded.isEmpty, let handler = onLeftoversDetected else { return }
        for appName in newlyAdded.sorted() {
            let fullPath = (trashDirectory as NSString).appendingPathComponent(appName)
            if let alert = inspectTrashedApp(at: fullPath) {
                handler(alert)
            }
        }
    }

    private func currentTrashedAppNames() -> Set<String> {
        guard let entries = try? FileManager.default.contentsOfDirectory(atPath: trashDirectory) else {
            return []
        }
        return Set(entries.filter { $0.hasSuffix(".app") })
    }

    private func inspectTrashedApp(at bundlePath: String) -> TrashedAppAlert? {
        let meta = InstalledAppScanner.readBundleMetadata(at: bundlePath)
        if let bid = meta.bundleID, bid.hasPrefix("com.apple.") || bid == "com.macbreeze.main" {
            return nil
        }
        let leftovers = leftoverScanner.scanLeftovers(appName: meta.name, bundleIdentifier: meta.bundleID)
        guard !leftovers.isEmpty else { return nil }
        return TrashedAppAlert(
            appName: meta.name,
            bundleIdentifier: meta.bundleID,
            trashedAppPath: bundlePath,
            leftovers: leftovers
        )
    }
}

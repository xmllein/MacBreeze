import CoreKit
import Foundation
import XPCKit

/// On-demand privileged XPC daemon (Process C).
/// Launched by launchd only when needed and exits automatically after 30s of inactivity (0 MB idle).
final class PrivilegedHelperDelegate: NSObject, NSXPCListenerDelegate, PrivilegedHelperProtocol, @unchecked Sendable {
    private var idleTimer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "com.macbreeze.helper.idle")

    override init() {
        super.init()
        resetIdleTimer()
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        newConnection.exportedInterface = NSXPCInterface(with: PrivilegedHelperProtocol.self)
        newConnection.exportedObject = self
        newConnection.resume()
        resetIdleTimer()
        return true
    }

    func ping(withReply reply: @escaping @Sendable (String) -> Void) {
        resetIdleTimer()
        reply("0.1.0")
    }

    func removeItems(atPaths paths: [String], withReply reply: @escaping @Sendable (Int64, String?) -> Void) {
        resetIdleTimer()
        var freed: Int64 = 0
        var lastError: String?

        for path in paths {
            let normalized = (path as NSString).standardizingPath
            guard PathSafetyGuard.isSafePrivilegedPath(normalized) else {
                lastError = "Rejected non-whitelisted path: \(normalized)"
                continue
            }

            if let attrs = try? FileManager.default.attributesOfItem(atPath: normalized),
               let size = attrs[.size] as? NSNumber {
                freed += size.int64Value
            }

            do {
                try FileManager.default.removeItem(atPath: normalized)
            } catch {
                lastError = error.localizedDescription
            }
        }

        reply(freed, lastError)
    }

    func purgeMemory(withReply reply: @escaping @Sendable (Bool, String?) -> Void) {
        resetIdleTimer()
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/sbin/purge")
        do {
            try proc.run()
            proc.waitUntilExit()
            reply(proc.terminationStatus == 0, nil)
        } catch {
            reply(false, error.localizedDescription)
        }
    }

    private func resetIdleTimer() {
        queue.async {
            self.idleTimer?.cancel()
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now() + 30)
            timer.setEventHandler {
                exit(0)
            }
            timer.resume()
            self.idleTimer = timer
        }
    }
}

let delegate = PrivilegedHelperDelegate()
let listener = NSXPCListener(machServiceName: XPCConstants.helperMachServiceName)
listener.delegate = delegate
listener.resume()
RunLoop.main.run()

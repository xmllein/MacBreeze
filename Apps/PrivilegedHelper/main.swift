import CoreKit
import Foundation
import Security
import XPCKit

/// Builds the code-signing requirement every XPC client must meet.
///
/// - Signed with a team (Developer ID / Apple Development): same team, identifier
///   `com.macbreeze.main` or `com.macbreeze.agent`.
/// - Ad-hoc signed (local builds): those identifiers pinned to the cdhash of the copies bundled
///   in the same `MacBreeze.app` as this helper.
/// - Anything else (unsigned helper, unexpected location): nil, and every client is refused.
enum ClientRequirementLoader {
    static func load() -> String? {
        guard let selfCode = selfStaticCode() else { return nil }
        let candidate: String?
        if let team = signingInformation(selfCode)?[kSecCodeInfoTeamIdentifier as String] as? String, !team.isEmpty {
            candidate = HelperClientRequirement.teamRequirement(teamID: team)
        } else {
            candidate = adHocRequirement(helperCode: selfCode)
        }
        guard let requirement = candidate, isCompilable(requirement) else { return nil }
        return requirement
    }

    private static func adHocRequirement(helperCode: SecStaticCode) -> String? {
        var pathURL: CFURL?
        guard SecCodeCopyPath(helperCode, [], &pathURL) == errSecSuccess, let helperURL = pathURL as URL? else { return nil }
        // MacBreeze.app/Contents/Library/LaunchServices/com.macbreeze.helper
        let appBundle = helperURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        guard appBundle.pathExtension == "app" else { return nil }

        let candidates: [(String, URL)] = [
            (XPCConstants.mainAppBundleID, appBundle),
            (XPCConstants.agentBundleID, appBundle.appendingPathComponent("Contents/Library/LoginItems/MenuBarAgent.app")),
        ]
        var hashes: [String: String] = [:]
        for (identifier, url) in candidates {
            if let hash = cdhash(of: url, expectedIdentifier: identifier) {
                hashes[identifier] = hash
            }
        }
        return HelperClientRequirement.cdhashRequirement(hashes)
    }

    private static func cdhash(of url: URL, expectedIdentifier: String) -> String? {
        var created: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &created) == errSecSuccess, let code = created,
              SecStaticCodeCheckValidity(code, [], nil) == errSecSuccess,
              let info = signingInformation(code),
              info[kSecCodeInfoIdentifier as String] as? String == expectedIdentifier,
              let unique = info[kSecCodeInfoUnique as String] as? Data
        else { return nil }
        return unique.map { String(format: "%02x", $0) }.joined()
    }

    private static func selfStaticCode() -> SecStaticCode? {
        var current: SecCode?
        guard SecCodeCopySelf([], &current) == errSecSuccess, let running = current else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(running, [], &staticCode) == errSecSuccess else { return nil }
        return staticCode
    }

    private static func signingInformation(_ code: SecStaticCode) -> [String: Any]? {
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess else {
            return nil
        }
        return info as? [String: Any]
    }

    private static func isCompilable(_ requirement: String) -> Bool {
        var compiled: SecRequirement?
        return SecRequirementCreateWithString(requirement as CFString, [], &compiled) == errSecSuccess
    }
}

/// On-demand privileged XPC daemon (Process C).
/// Registered by MainApp with `SMAppService.daemon(plistName:)`; launchd starts it on the first
/// XPC message and it exits after 30 s of inactivity.
final class PrivilegedHelperDelegate: NSObject, NSXPCListenerDelegate, PrivilegedHelperProtocol, @unchecked Sendable {
    private var idleTimer: DispatchSourceTimer?
    private let queue = DispatchQueue(label: "com.macbreeze.helper.idle")
    private let clientRequirement: String?

    init(clientRequirement: String?) {
        self.clientRequirement = clientRequirement
        super.init()
        if clientRequirement == nil {
            NSLog("MacBreeze helper: could not build a client code-signing requirement; refusing all connections")
        }
        resetIdleTimer()
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        guard let clientRequirement else { return false }
        // The connection checks the peer's signature against this requirement before delivering
        // any message and invalidates the connection when it does not match.
        newConnection.setCodeSigningRequirement(clientRequirement)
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
        var freed: UInt64 = 0
        var errors: [String] = []

        for path in paths {
            let resolved: ResolvedPrivilegedPath
            switch PrivilegedPathValidator.resolve(path) {
            case .failure(let rejection):
                errors.append("Rejected \(path): \(rejection)")
                continue
            case .success(let value):
                resolved = value
            }

            // Recursive on-disk size; `fts` with FTS_PHYSICAL does not follow symlinks.
            let before = FastDirectoryWalker.scanDirectory(at: resolved.path, maxTopEntries: 0).totalBytes
            do {
                try PrivilegedPathValidator.remove(resolved)
                freed &+= before
            } catch {
                let remaining = FastDirectoryWalker.scanDirectory(at: resolved.path, maxTopEntries: 0).totalBytes
                freed &+= before &- min(before, remaining)
                errors.append("\(error)")
            }
        }

        let message: String? = errors.isEmpty ? nil : errors.prefix(5).joined(separator: "\n")
            + (errors.count > 5 ? "\n… and \(errors.count - 5) more" : "")
        reply(Int64(clamping: freed), message)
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

let delegate = PrivilegedHelperDelegate(clientRequirement: ClientRequirementLoader.load())
let listener = NSXPCListener(machServiceName: XPCConstants.helperMachServiceName)
listener.delegate = delegate
listener.resume()
RunLoop.main.run()

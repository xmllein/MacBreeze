import Foundation

public enum XPCConstants {
    public static let helperMachServiceName = "com.macbreeze.helper"
    public static let mainAppBundleID = "com.macbreeze.main"
    public static let agentBundleID = "com.macbreeze.agent"
}

/// XPC protocol exposed by the on-demand PrivilegedHelper daemon.
/// The daemon accepts only clients that meet `HelperClientRequirement`, and only allow-listed
/// paths that pass `PrivilegedPathValidator.resolve` (no `..`, no symlinked folders).
@objc(PrivilegedHelperProtocol)
public protocol PrivilegedHelperProtocol {
    func removeItems(atPaths paths: [String], withReply reply: @escaping @Sendable (Int64, String?) -> Void)
    func purgeMemory(withReply reply: @escaping @Sendable (Bool, String?) -> Void)
    func ping(withReply reply: @escaping @Sendable (String) -> Void)
}

private struct UncheckedConnectionBox: @unchecked Sendable {
    let connection: NSXPCConnection
}

/// Safe client wrapper around NSXPCConnection for on-demand privileged tasks.
public final class PrivilegedHelperClient: Sendable {
    public init() {}

    public func isAvailable() async -> Bool {
        await withCheckedContinuation { continuation in
            let conn = NSXPCConnection(machServiceName: XPCConstants.helperMachServiceName, options: .privileged)
            let box = UncheckedConnectionBox(connection: conn)
            conn.remoteObjectInterface = NSXPCInterface(with: PrivilegedHelperProtocol.self)
            conn.resume()

            let proxy = conn.remoteObjectProxyWithErrorHandler { _ in
                box.connection.invalidate()
                continuation.resume(returning: false)
            } as? PrivilegedHelperProtocol

            guard let proxy else {
                box.connection.invalidate()
                continuation.resume(returning: false)
                return
            }

            proxy.ping { version in
                box.connection.invalidate()
                continuation.resume(returning: !version.isEmpty)
            }
        }
    }

    public func removePrivilegedPaths(_ paths: [String]) async throws -> Int64 {
        try await withCheckedThrowingContinuation { continuation in
            let conn = NSXPCConnection(machServiceName: XPCConstants.helperMachServiceName, options: .privileged)
            let box = UncheckedConnectionBox(connection: conn)
            conn.remoteObjectInterface = NSXPCInterface(with: PrivilegedHelperProtocol.self)
            conn.resume()

            let proxy = conn.remoteObjectProxyWithErrorHandler { error in
                box.connection.invalidate()
                continuation.resume(throwing: error)
            } as? PrivilegedHelperProtocol

            guard let proxy else {
                box.connection.invalidate()
                continuation.resume(throwing: NSError(
                    domain: "PrivilegedHelperClient",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "XPC proxy unavailable"]
                ))
                return
            }

            proxy.removeItems(atPaths: paths) { freedBytes, errorMessage in
                box.connection.invalidate()
                if let errorMessage {
                    continuation.resume(throwing: NSError(
                        domain: "PrivilegedHelperClient",
                        code: -2,
                        userInfo: [NSLocalizedDescriptionKey: errorMessage]
                    ))
                } else {
                    continuation.resume(returning: freedBytes)
                }
            }
        }
    }

    public func purgeMemory() async -> Bool {
        await withCheckedContinuation { continuation in
            let conn = NSXPCConnection(machServiceName: XPCConstants.helperMachServiceName, options: .privileged)
            let box = UncheckedConnectionBox(connection: conn)
            conn.remoteObjectInterface = NSXPCInterface(with: PrivilegedHelperProtocol.self)
            conn.resume()

            let proxy = conn.remoteObjectProxyWithErrorHandler { _ in
                box.connection.invalidate()
                continuation.resume(returning: false)
            } as? PrivilegedHelperProtocol

            guard let proxy else {
                box.connection.invalidate()
                continuation.resume(returning: false)
                return
            }

            proxy.purgeMemory { ok, _ in
                box.connection.invalidate()
                continuation.resume(returning: ok)
            }
        }
    }
}

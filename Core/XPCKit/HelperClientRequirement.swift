import Foundation

/// Code-signing requirement strings the privileged helper applies to each XPC client with
/// `NSXPCConnection.setCodeSigningRequirement(_:)`.
public enum HelperClientRequirement {
    /// Signing identifiers allowed to talk to the helper.
    public static let allowedClientIdentifiers = [XPCConstants.mainAppBundleID, XPCConstants.agentBundleID]

    /// Requirement for a build signed with an Apple-issued certificate (Developer ID or Apple
    /// Development): the client must be signed by the same team, with an allowed identifier.
    public static func teamRequirement(teamID: String) -> String? {
        guard isValidTeamID(teamID) else { return nil }
        let identifiers = allowedClientIdentifiers.map { "identifier \"\($0)\"" }.joined(separator: " or ")
        return "anchor apple generic and certificate leaf[subject.OU] = \"\(teamID)\" and (\(identifiers))"
    }

    /// Requirement for an ad-hoc signed build, which has no team: each allowed identifier is pinned
    /// to the code directory hash of the copy bundled next to the helper.
    ///
    /// `cdhashes` maps a signing identifier to its hex cdhash. Identifiers without a valid hash are
    /// left out; nil when none remain, and the helper then refuses every client.
    public static func cdhashRequirement(_ cdhashes: [String: String]) -> String? {
        let clauses = allowedClientIdentifiers.compactMap { identifier -> String? in
            guard let hash = cdhashes[identifier]?.lowercased(), isValidCDHash(hash) else { return nil }
            return "(identifier \"\(identifier)\" and cdhash H\"\(hash)\")"
        }
        return clauses.isEmpty ? nil : clauses.joined(separator: " or ")
    }

    static func isValidTeamID(_ teamID: String) -> Bool {
        teamID.count == 10 && teamID.allSatisfy { ($0.isASCII && $0.isUppercase) || ($0.isASCII && $0.isNumber) }
    }

    /// SHA-1 (40) or SHA-256 truncated (40) cdhashes are 20 bytes; accept up to a full SHA-256.
    static func isValidCDHash(_ hash: String) -> Bool {
        (hash.count == 40 || hash.count == 64) && hash.allSatisfy(\.isHexDigit)
    }
}

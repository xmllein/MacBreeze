import CoreKit
import Foundation

/// Loads modular built-in JSON rules (`rules/system.json`, `rules/apps.json`, `rules/browsers.json`)
/// and optionally merges user-contributed overrides from `~/Library/Application Support/MacBreeze/rules/`.
public enum RuleLoader {
    private static let builtInRuleFiles = ["system", "apps", "browsers"]

    /// The bundle holding `rules/`: the copy inside the packaged `.app`, else SwiftPM's `Bundle.module`.
    private static var rulesBundle: Bundle {
        ResourceBundleLocator.packagedBundle(named: "MacBreeze_JunkCleanKit") ?? .module
    }

    public static var userRulesDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MacBreeze/rules", isDirectory: true)
    }

    public static func loadDefaultRules(includeUserOverrides: Bool = true) throws -> [CleanerRule] {
        var orderedRules: [CleanerRule] = []
        var indexByID: [String: Int] = [:]

        let resources = rulesBundle
        for name in builtInRuleFiles {
            guard let url = resources.url(forResource: name, withExtension: "json", subdirectory: "rules")
                ?? resources.url(forResource: name, withExtension: "json") else {
                throw NSError(
                    domain: "RuleLoader",
                    code: 404,
                    userInfo: [NSLocalizedDescriptionKey: "Missing built-in rule file: \(name).json"]
                )
            }
            let rules = try loadRules(from: url)
            merge(rules, into: &orderedRules, indexByID: &indexByID)
        }

        if includeUserOverrides,
           let userFiles = try? FileManager.default.contentsOfDirectory(
               at: userRulesDirectory,
               includingPropertiesForKeys: nil
           ) {
            for file in userFiles.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where file.pathExtension == "json" {
                if let customRules = try? loadRules(from: file) {
                    merge(customRules, into: &orderedRules, indexByID: &indexByID)
                }
            }
        }

        return orderedRules
    }

    public static func loadRules(from url: URL) throws -> [CleanerRule] {
        let data = try Data(contentsOf: url)
        let manifest = try JSONDecoder().decode(RuleManifest.self, from: data)
        return manifest.rules
    }

    public static func expandPath(_ rawPath: String) -> String {
        PathSafetyGuard.expandPath(rawPath)
    }

    private static func merge(
        _ incoming: [CleanerRule],
        into ordered: inout [CleanerRule],
        indexByID: inout [String: Int]
    ) {
        for rule in incoming {
            if let existingIndex = indexByID[rule.id] {
                ordered[existingIndex] = rule
            } else {
                indexByID[rule.id] = ordered.count
                ordered.append(rule)
            }
        }
    }
}

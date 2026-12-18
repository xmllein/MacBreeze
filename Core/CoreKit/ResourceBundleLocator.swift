import Foundation

/// Finds a SwiftPM resource bundle inside a packaged `.app`.
///
/// The `Bundle.module` accessor that `swift build` generates looks next to the executable's bundle
/// (the `.app` root) and then at the absolute build path on the machine that built it. A signed
/// `.app` keeps resources in `Contents/Resources`, and the build path does not exist on users' Macs,
/// where `Bundle.module` would stop the process with a fatal error. Callers ask this locator first
/// and fall back to `Bundle.module` only for `swift run` and tests.
public enum ResourceBundleLocator {
    /// - Parameter name: the bundle's name without extension, `<Package>_<Target>`, e.g. `MacBreeze_JunkCleanKit`.
    public static func packagedBundle(named name: String) -> Bundle? {
        let fileName = name + ".bundle"
        let candidates: [URL?] = [
            Bundle.main.resourceURL?.appendingPathComponent(fileName),
            Bundle.main.bundleURL.appendingPathComponent(fileName),
            Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent(fileName),
        ]
        for case let url? in candidates {
            if let bundle = Bundle(url: url) {
                return bundle
            }
        }
        return nil
    }
}

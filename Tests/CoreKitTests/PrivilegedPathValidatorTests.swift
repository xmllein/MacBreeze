import CoreKit
import Foundation
import XCTest

final class PrivilegedPathValidatorTests: XCTestCase {
    private var sandbox: URL!
    /// Plays the role of `/Library/Caches/`: the only folder the helper may delete inside.
    private var allowed: URL!
    /// Plays the role of everything outside the allow-list.
    private var outside: URL!
    private var prefixes: [String] { [allowed.path + "/"] }

    override func setUpWithError() throws {
        // FileManager's temporary directory is under /var on macOS, which is a symlink to
        // /private/var: this also covers canonicalizing the allow-listed folder itself.
        sandbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("macbreeze_privpath_\(UUID().uuidString)")
        allowed = sandbox.appendingPathComponent("allowed")
        outside = sandbox.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: allowed, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: sandbox)
    }

    private func write(_ url: URL, bytes: Int = 4096) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0x5A, count: bytes).write(to: url)
    }

    private func exists(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0
    }

    private func canonical(_ url: URL) -> String {
        guard let resolved = realpath(url.path, nil) else { return url.path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    // MARK: - Lexical checks

    func testDotDotTraversalIsRejected() {
        XCTAssertFalse(PathSafetyGuard.isSafePrivilegedPath("/Library/Caches/../../etc/passwd"))
        XCTAssertFalse(PathSafetyGuard.isSafePrivilegedPath("/Library/Caches/foo/../../Keychains/x"))
        XCTAssertFalse(PathSafetyGuard.isSafePrivilegedPath("/Library/Caches/./com.example"))
        XCTAssertFalse(PathSafetyGuard.isSafePrivilegedPath("Library/Caches/com.example"))
        XCTAssertFalse(PathSafetyGuard.isSafePrivilegedPath("/Library/Caches"))
        XCTAssertFalse(PathSafetyGuard.isSafePrivilegedPath("/Library/Caches/"))
        XCTAssertFalse(PathSafetyGuard.isSafePrivilegedPath("/Library/CachesEvil/x"))
        XCTAssertTrue(PathSafetyGuard.isSafePrivilegedPath("/Library/Caches/com.example.cache"))
        XCTAssertTrue(PathSafetyGuard.isSafePrivilegedPath("/Library/Caches//com.example.cache"))

        XCTAssertEqual(
            PrivilegedPathValidator.resolve(allowed.path + "/../outside/victim", allowedPrefixes: prefixes).rejection,
            .traversal
        )
        XCTAssertEqual(
            PrivilegedPathValidator.resolve("relative/path", allowedPrefixes: prefixes).rejection,
            .notAbsolute
        )
        XCTAssertEqual(
            PrivilegedPathValidator.resolve(allowed.path, allowedPrefixes: prefixes).rejection,
            .outsideAllowList
        )
        XCTAssertEqual(
            PrivilegedPathValidator.resolve(outside.path + "/victim", allowedPrefixes: prefixes).rejection,
            .outsideAllowList
        )
    }

    // MARK: - Symlinks

    func testSymlinkedIntermediateDirectoryIsRejected() throws {
        let victim = outside.appendingPathComponent("victim/secret.db")
        try write(victim)
        let link = allowed.appendingPathComponent("com.example.cache")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)

        // Lexically fine: the string is under the allowed folder.
        let requested = link.appendingPathComponent("victim/secret.db").path
        XCTAssertTrue(PathSafetyGuard.isSafePrivilegedPath(requested, allowedPrefixes: prefixes))

        guard case .failure(.symlinkComponent(let component)) =
            PrivilegedPathValidator.resolve(requested, allowedPrefixes: prefixes)
        else {
            return XCTFail("expected a symlink rejection")
        }
        XCTAssertTrue(component.hasSuffix("/allowed/com.example.cache"))
        XCTAssertTrue(exists(victim))
    }

    func testSymlinkedAllowedRootIsCanonicalized() throws {
        // A trusted alias of the allowed folder (like /var -> /private/var) is resolved once,
        // and the item below it is accepted under its canonical path.
        let alias = sandbox.appendingPathComponent("alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: allowed)
        let file = allowed.appendingPathComponent("item.log")
        try write(file)

        let resolved = try PrivilegedPathValidator.resolve(
            alias.appendingPathComponent("item.log").path,
            allowedPrefixes: [alias.path + "/"]
        ).get()
        XCTAssertEqual(resolved.path, canonical(file))
    }

    func testFinalSymlinkIsRemovedWithoutTouchingTarget() throws {
        let victim = outside.appendingPathComponent("keep.txt")
        try write(victim)
        let link = allowed.appendingPathComponent("link-to-victim")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: victim)

        let resolved = try PrivilegedPathValidator.resolve(link.path, allowedPrefixes: prefixes).get()
        try PrivilegedPathValidator.remove(resolved)

        XCTAssertFalse(exists(link))
        XCTAssertTrue(exists(victim))
    }

    // MARK: - Removal

    func testRemoveDeletesTreeButNotSymlinkTargets() throws {
        let dir = allowed.appendingPathComponent("com.example.cache")
        try write(dir.appendingPathComponent("a.bin"), bytes: 8192)
        try write(dir.appendingPathComponent("nested/deeper/b.bin"), bytes: 8192)
        let victim = outside.appendingPathComponent("victim/keep.txt")
        try write(victim)
        try FileManager.default.createSymbolicLink(
            at: dir.appendingPathComponent("nested/escape"),
            withDestinationURL: outside.appendingPathComponent("victim")
        )

        let resolved = try PrivilegedPathValidator.resolve(dir.path, allowedPrefixes: prefixes).get()
        XCTAssertEqual(resolved.path, canonical(dir))

        // Freed bytes are counted recursively, not from the directory entry's own size.
        let bytes = FastDirectoryWalker.scanDirectory(at: resolved.path, maxTopEntries: 0).totalBytes
        XCTAssertGreaterThanOrEqual(bytes, 16384)

        try PrivilegedPathValidator.remove(resolved)

        XCTAssertFalse(exists(dir))
        XCTAssertTrue(exists(victim))
        XCTAssertTrue(exists(allowed))
    }

    func testComponentSwappedForSymlinkAfterCheckIsNotFollowed() throws {
        let parent = allowed.appendingPathComponent("com.example.cache")
        try write(parent.appendingPathComponent("victim/secret.db"))
        let victim = outside.appendingPathComponent("victim/secret.db")
        try write(victim)

        let resolved = try PrivilegedPathValidator.resolve(
            parent.appendingPathComponent("victim/secret.db").path,
            allowedPrefixes: prefixes
        ).get()

        // Race: replace the checked folder with a symlink before removal runs.
        try FileManager.default.removeItem(at: parent)
        try FileManager.default.createSymbolicLink(at: parent, withDestinationURL: outside)

        XCTAssertThrowsError(try PrivilegedPathValidator.remove(resolved))
        XCTAssertTrue(exists(victim))
    }
}

private extension Result {
    var rejection: Failure? {
        if case .failure(let error) = self { return error }
        return nil
    }
}

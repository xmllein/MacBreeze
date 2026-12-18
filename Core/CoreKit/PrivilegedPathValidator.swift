import Darwin
import Foundation

/// Why the privileged helper refused a path.
public enum PrivilegedPathRejection: Error, Equatable, Sendable, CustomStringConvertible {
    /// The path is not absolute, or contains a NUL byte.
    case notAbsolute
    /// The path contains a `.` or `..` component.
    case traversal
    /// The path is not strictly below one of the allowed folders.
    case outsideAllowList
    /// A component of the path does not exist.
    case notFound(String)
    /// A component above the item being removed is a symbolic link.
    case symlinkComponent(String)
    /// A component above the item being removed is not a directory.
    case notADirectory(String)
    /// `realpath` of the parent folder differs from the checked path, or the resolved path
    /// fails `PathSafetyGuard.isSafePrivilegedPath`.
    case resolvedMismatch(String)

    public var description: String {
        switch self {
        case .notAbsolute: return "path is not absolute"
        case .traversal: return "path contains '.' or '..'"
        case .outsideAllowList: return "path is not inside an allowed folder"
        case .notFound(let p): return "no such file: \(p)"
        case .symlinkComponent(let p): return "path goes through a symbolic link: \(p)"
        case .notADirectory(let p): return "not a directory: \(p)"
        case .resolvedMismatch(let p): return "path resolves somewhere else: \(p)"
        }
    }
}

/// A path that passed `PrivilegedPathValidator.resolve`.
public struct ResolvedPrivilegedPath: Sendable, Equatable {
    /// Canonical absolute path. No component above `name` is a symlink.
    public let path: String
    /// Components from `/` to the parent folder of `name`.
    public let parentComponents: [String]
    /// Last component; if it is a symlink, the link itself is removed, never its target.
    public let name: String
}

/// A failed system call while removing a resolved path.
public struct PrivilegedRemovalError: Error, Equatable, Sendable, CustomStringConvertible {
    public let path: String
    public let code: Int32

    public var description: String {
        "\(path): \(String(cString: strerror(code)))"
    }
}

/// Path checks and removal for the root helper.
///
/// The allow-listed folders (for example `/Library/Caches`) are writable by admin users, so
/// string checks alone are not enough: a symlink placed under an allowed folder would point a
/// root `removeItem` anywhere. `resolve` therefore checks every component with `lstat` and
/// refuses any symlink above the item, and `remove` re-walks the same components with
/// `openat(O_NOFOLLOW)` and deletes relative to the opened parent, so a component swapped for a
/// symlink after the check makes the removal fail instead of following it.
public enum PrivilegedPathValidator {
    /// Components of an absolute path with no `.` or `..`, or nil.
    static func lexicalComponents(of path: String) -> [String]? {
        try? parse(path).get()
    }

    private static func parse(_ path: String) -> Result<[String], PrivilegedPathRejection> {
        guard path.hasPrefix("/"), !path.contains("\0") else { return .failure(.notAbsolute) }
        let parts = path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        if parts.contains(where: { $0 == "." || $0 == ".." }) { return .failure(.traversal) }
        return .success(parts)
    }

    /// Returns the canonical root components and the remainder when `components` lies strictly
    /// below one of `allowedPrefixes`, written either as listed or in canonical form.
    static func matchAllowedRoot(
        _ components: [String],
        allowedPrefixes: [String]
    ) -> (root: [String], remainder: [String])? {
        for prefix in allowedPrefixes {
            guard let lexical = lexicalComponents(of: prefix), !lexical.isEmpty else { continue }
            let canonical = realpathString(prefix).flatMap(lexicalComponents(of:)) ?? lexical
            for candidate in [lexical, canonical]
            where components.count > candidate.count && Array(components.prefix(candidate.count)) == candidate {
                return (canonical, Array(components.dropFirst(candidate.count)))
            }
        }
        return nil
    }

    /// Checks `rawPath` against the allow-list and the file system.
    ///
    /// The allowed folder is canonicalized with `realpath` (so `/var/db/diagnostics` becomes
    /// `/private/var/db/diagnostics`). Every component below `/` is then checked with `lstat`:
    /// all but the last must be real directories, not symlinks. Finally `realpath` of the parent
    /// must equal the checked parent, and the resolved path must pass
    /// `PathSafetyGuard.isSafePrivilegedPath`.
    public static func resolve(
        _ rawPath: String,
        allowedPrefixes: [String] = PathSafetyGuard.privilegedAllowedPrefixes
    ) -> Result<ResolvedPrivilegedPath, PrivilegedPathRejection> {
        let components: [String]
        switch parse(rawPath) {
        case .failure(let rejection): return .failure(rejection)
        case .success(let parts): components = parts
        }
        guard let match = matchAllowedRoot(components, allowedPrefixes: allowedPrefixes) else {
            return .failure(.outsideAllowList)
        }

        let full = match.root + match.remainder
        var current = ""
        for (index, component) in full.enumerated() {
            current += "/" + component
            var st = stat()
            guard lstat(current, &st) == 0 else { return .failure(.notFound(current)) }
            if index == full.count - 1 { break }
            let type = st.st_mode & S_IFMT
            if type == S_IFLNK { return .failure(.symlinkComponent(current)) }
            guard type == S_IFDIR else { return .failure(.notADirectory(current)) }
        }

        let parentComponents = Array(full.dropLast())
        let parentPath = "/" + parentComponents.joined(separator: "/")
        guard let realParent = realpathString(parentPath), realParent == parentPath else {
            return .failure(.resolvedMismatch(parentPath))
        }
        let name = full[full.count - 1]
        let resolved = realParent + "/" + name
        guard PathSafetyGuard.isSafePrivilegedPath(resolved, allowedPrefixes: allowedPrefixes) else {
            return .failure(.resolvedMismatch(resolved))
        }
        return .success(ResolvedPrivilegedPath(path: resolved, parentComponents: parentComponents, name: name))
    }

    /// Removes a resolved path without following symlinks.
    ///
    /// Opens each parent component from `/` with `O_NOFOLLOW | O_DIRECTORY`, then deletes `name`
    /// relative to that descriptor. Folders are emptied the same way and are not crossed into
    /// other volumes. Symlinks inside the tree are unlinked, never followed.
    public static func remove(_ resolved: ResolvedPrivilegedPath) throws {
        var fd = open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard fd >= 0 else { throw PrivilegedRemovalError(path: "/", code: errno) }

        var walked = ""
        for component in resolved.parentComponents {
            walked += "/" + component
            let next = openat(fd, component, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            let code = errno
            close(fd)
            guard next >= 0 else { throw PrivilegedRemovalError(path: walked, code: code) }
            fd = next
        }
        defer { close(fd) }

        var st = stat()
        guard fstatat(fd, resolved.name, &st, AT_SYMLINK_NOFOLLOW) == 0 else {
            throw PrivilegedRemovalError(path: resolved.path, code: errno)
        }
        try removeEntry(parentFD: fd, name: resolved.name, path: resolved.path, info: st, device: st.st_dev)
    }

    private static func removeEntry(parentFD: Int32, name: String, path: String, info: stat, device: dev_t) throws {
        guard (info.st_mode & S_IFMT) == S_IFDIR else {
            guard unlinkat(parentFD, name, 0) == 0 else { throw PrivilegedRemovalError(path: path, code: errno) }
            return
        }
        guard info.st_dev == device else { throw PrivilegedRemovalError(path: path, code: EXDEV) }

        let dirFD = openat(parentFD, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard dirFD >= 0 else { throw PrivilegedRemovalError(path: path, code: errno) }
        defer { close(dirFD) }

        var firstError: Error?
        for child in try entryNames(in: dirFD, path: path) {
            let childPath = path + "/" + child
            var childInfo = stat()
            guard fstatat(dirFD, child, &childInfo, AT_SYMLINK_NOFOLLOW) == 0 else {
                if errno != ENOENT, firstError == nil { firstError = PrivilegedRemovalError(path: childPath, code: errno) }
                continue
            }
            do {
                try removeEntry(parentFD: dirFD, name: child, path: childPath, info: childInfo, device: device)
            } catch {
                if firstError == nil { firstError = error }
            }
        }
        if let firstError { throw firstError }

        guard unlinkat(parentFD, name, AT_REMOVEDIR) == 0 else { throw PrivilegedRemovalError(path: path, code: errno) }
    }

    /// Lists a directory before anything in it is deleted (deleting while reading can skip entries).
    private static func entryNames(in dirFD: Int32, path: String) throws -> [String] {
        // fdopendir takes ownership of the descriptor it is given, so hand it a duplicate.
        let readFD = dup(dirFD)
        guard readFD >= 0 else { throw PrivilegedRemovalError(path: path, code: errno) }
        guard let dir = fdopendir(readFD) else {
            let code = errno
            close(readFD)
            throw PrivilegedRemovalError(path: path, code: code)
        }
        defer { closedir(dir) }

        var names: [String] = []
        while let entry = readdir(dir) {
            var raw = entry.pointee.d_name
            let capacity = MemoryLayout.size(ofValue: raw)
            let name = withUnsafePointer(to: &raw) {
                $0.withMemoryRebound(to: CChar.self, capacity: capacity) { String(cString: $0) }
            }
            if name != "." && name != ".." { names.append(name) }
        }
        return names
    }

    static func realpathString(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}

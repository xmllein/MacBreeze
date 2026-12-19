import Foundation

/// A file or folder MacBreeze moved to the Trash: where it was and where it is now, so it can
/// be put back.
public struct TrashedItem: Sendable, Equatable {
    public let originalPath: String
    public let trashedPath: String

    public init(originalPath: String, trashedPath: String) {
        self.originalPath = originalPath
        self.trashedPath = trashedPath
    }
}

/// Moves items MacBreeze put in the Trash back where they were.
public enum TrashRestorer {
    public struct Result: Sendable, Equatable {
        /// Original paths of the items that are back in place.
        public let restoredPaths: [String]
        /// Original paths of the items that could not be put back: gone from the Trash, the
        /// original folder no longer exists, or something new already sits at the original path.
        public let failedPaths: [String]

        public init(restoredPaths: [String], failedPaths: [String]) {
            self.restoredPaths = restoredPaths
            self.failedPaths = failedPaths
        }
    }

    /// Moves `trashedPath` back to `originalPath` for each item. Never overwrites: an item whose
    /// original path is taken again stays in the Trash.
    public static func restore(_ items: [TrashedItem]) -> Result {
        let fm = FileManager.default
        var restored: [String] = []
        var failed: [String] = []

        for item in items {
            let parent = (item.originalPath as NSString).deletingLastPathComponent
            var parentIsDirectory: ObjCBool = false
            guard itemExists(atPath: item.trashedPath, fileManager: fm),
                  !itemExists(atPath: item.originalPath, fileManager: fm),
                  fm.fileExists(atPath: parent, isDirectory: &parentIsDirectory),
                  parentIsDirectory.boolValue
            else {
                failed.append(item.originalPath)
                continue
            }
            do {
                try fm.moveItem(
                    at: URL(fileURLWithPath: item.trashedPath),
                    to: URL(fileURLWithPath: item.originalPath)
                )
                restored.append(item.originalPath)
            } catch {
                failed.append(item.originalPath)
            }
        }

        return Result(restoredPaths: restored, failedPaths: failed)
    }

    /// True when something, even a broken symbolic link, is at `path`.
    private static func itemExists(atPath path: String, fileManager: FileManager) -> Bool {
        (try? fileManager.attributesOfItem(atPath: path)) != nil
    }
}

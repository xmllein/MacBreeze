import Dispatch
import Foundation

/// Helpers shared by the scanners for running independent walks or hashes on several cores
/// and for reporting progress without flooding the interface with updates.
public enum ScanConcurrency {
    /// How many independent walks or hashes to run at once. They are mostly I/O bound and an
    /// SSD serves several at the same time well; past about six the gain is gone and the
    /// interface starts losing CPU time to the scan.
    public static func width(for itemCount: Int, cap: Int = 6) -> Int {
        let cores = max(1, ProcessInfo.processInfo.activeProcessorCount)
        return max(1, min(itemCount, cap, cores))
    }

    /// Runs `transform` over `items` with at most `width` of them running at once and returns
    /// the results in the order of `items`. Items that were not reached because the task was
    /// cancelled are nil. `onCompleted` is called after each item, one call at a time.
    public static func orderedMap<T: Sendable, R: Sendable>(
        _ items: [T],
        width: Int? = nil,
        transform: @escaping @Sendable (T) -> R,
        onCompleted: (@Sendable (_ completedCount: Int, _ item: T) -> Void)? = nil
    ) async -> [R?] {
        guard !items.isEmpty else { return [] }
        let limit = max(1, width ?? Self.width(for: items.count))
        var results = [R?](repeating: nil, count: items.count)

        await withTaskGroup(of: (Int, R).self) { group in
            var nextIndex = 0
            var completed = 0
            while nextIndex < min(limit, items.count) {
                let index = nextIndex
                let item = items[index]
                group.addTask { (index, transform(item)) }
                nextIndex += 1
            }
            while let pair = await group.next() {
                results[pair.0] = pair.1
                completed += 1
                onCompleted?(completed, items[pair.0])
                if Task.isCancelled {
                    group.cancelAll()
                    continue
                }
                if nextIndex < items.count {
                    let index = nextIndex
                    let item = items[index]
                    group.addTask { (index, transform(item)) }
                    nextIndex += 1
                }
            }
        }
        return results
    }
}

/// Lets a progress update through at most once per `interval`, from any thread. Scanners call
/// it for every sampled path; the interface only needs a few updates a second.
public final class ProgressThrottle: @unchecked Sendable {
    private let lock = NSLock()
    private let intervalNanos: UInt64
    private var lastEmit: UInt64?

    public init(interval: TimeInterval = 0.05) {
        intervalNanos = UInt64(max(0, interval) * 1_000_000_000)
    }

    public func shouldEmit() -> Bool {
        let now = DispatchTime.now().uptimeNanoseconds
        lock.lock()
        defer { lock.unlock() }
        if let lastEmit, now &- lastEmit < intervalNanos {
            return false
        }
        lastEmit = now
        return true
    }
}

/// A value guarded by a lock, for counters that concurrent scan tasks update together.
public final class LockedValue<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    public init(_ value: Value) {
        self.value = value
    }

    public func withLock<Result>(_ body: (inout Value) throws -> Result) rethrows -> Result {
        lock.lock()
        defer { lock.unlock() }
        return try body(&value)
    }
}

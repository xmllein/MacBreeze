import CoreGraphics
import CoreKit
import Darwin
import Foundation
import ImageIO

/// Offline perceptual-hash (64-bit dHash) similar photo scanner.
/// Uses ImageIO thumbnail decoding to keep peak memory low even on large photo folders.
public final class SimilarPhotoScanner: Sendable {
    public let scanRoots: [String]
    public let sensitivity: SimilaritySensitivity
    public let minSizeBytes: UInt64

    public static let supportedExtensions: Set<String> = [
        "jpg", "jpeg", "png", "heic", "heif", "webp", "tiff", "tif", "bmp",
    ]

    private static let skippedDirectoryNames: Set<String> = [
        ".Trash", ".git", "node_modules", ".build", "DerivedData", "Library",
    ]

    private static let skippedBundleExtensions: Set<String> = [
        "app", "framework", "bundle", "photoslibrary", "xcodeproj", "xcworkspace",
    ]

    public static func defaultPhotoRoots() -> [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            home + "/Pictures",
            home + "/Desktop",
            home + "/Downloads",
        ].filter { FileManager.default.fileExists(atPath: $0) }
    }

    public init(
        scanRoots: [String]? = nil,
        sensitivity: SimilaritySensitivity = .balanced,
        minSizeBytes: UInt64 = 1_024
    ) {
        self.scanRoots = scanRoots ?? Self.defaultPhotoRoots()
        self.sensitivity = sensitivity
        self.minSizeBytes = minSizeBytes
    }

    public func scan() -> AsyncStream<SimilarPhotoScanProgress> {
        let roots = self.scanRoots
        let maxDist = self.sensitivity.maxHammingDistance
        let minSize = self.minSizeBytes

        return AsyncStream { continuation in
            let task = Task.detached(priority: .utility) {
                let candidates = Self.collectImageFiles(roots: roots, minSizeBytes: minSize)
                let total = candidates.count

                if Task.isCancelled {
                    continuation.finish()
                    return
                }

                var analyzed: [SimilarPhotoItem] = []
                analyzed.reserveCapacity(total)

                for (index, candidate) in candidates.enumerated() {
                    if Task.isCancelled { break }
                    if let item = autoreleasepool(invoking: { Self.analyzeImage(candidate) }) {
                        analyzed.append(item)
                    }
                    if index % 10 == 0 || index == total - 1 {
                        continuation.yield(
                            SimilarPhotoScanProgress(
                                currentPath: candidate.path,
                                scannedPhotos: index + 1,
                                totalCandidates: total,
                                groups: [],
                                isFinished: false
                            )
                        )
                    }
                }

                if Task.isCancelled {
                    continuation.finish()
                    return
                }

                let groups = Self.clusterPhotos(analyzed, maxHammingDistance: maxDist)

                continuation.yield(
                    SimilarPhotoScanProgress(
                        currentPath: "",
                        scannedPhotos: total,
                        totalCandidates: total,
                        groups: groups,
                        isFinished: true
                    )
                )
                continuation.finish()
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    /// Computes 64-bit difference hash (dHash) and Laplacian sharpness score from a CGImage.
    public static func computePerceptualFingerprint(from image: CGImage) -> (dHash: UInt64, sharpness: Double) {
        // 1. 9x8 grayscale for 64-bit horizontal gradient dHash
        let hashW = 9
        let hashH = 8
        var gray = [UInt8](repeating: 0, count: hashW * hashH)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        if let ctx = CGContext(
            data: &gray,
            width: hashW,
            height: hashH,
            bitsPerComponent: 8,
            bytesPerRow: hashW,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) {
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: hashW, height: hashH))
        }

        var hash: UInt64 = 0
        var bit: UInt64 = 1
        for y in 0..<hashH {
            let row = y * hashW
            for x in 0..<(hashW - 1) {
                if gray[row + x] > gray[row + x + 1] {
                    hash |= bit
                }
                bit <<= 1
            }
        }

        // 2. 64x64 grayscale Laplacian variance for sharpness estimation
        let sharpSize = 64
        var small = [UInt8](repeating: 0, count: sharpSize * sharpSize)
        if let sCtx = CGContext(
            data: &small,
            width: sharpSize,
            height: sharpSize,
            bitsPerComponent: 8,
            bytesPerRow: sharpSize,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) {
            sCtx.interpolationQuality = .low
            sCtx.draw(image, in: CGRect(x: 0, y: 0, width: sharpSize, height: sharpSize))
        }

        var sum: Double = 0
        var sumSq: Double = 0
        let innerCount = Double((sharpSize - 2) * (sharpSize - 2))
        for y in 1..<(sharpSize - 1) {
            let row = y * sharpSize
            for x in 1..<(sharpSize - 1) {
                let c = Int(small[row + x])
                let lap = Double(
                    Int(small[row - sharpSize + x])
                        + Int(small[row + sharpSize + x])
                        + Int(small[row + x - 1])
                        + Int(small[row + x + 1])
                        - 4 * c
                )
                sum += lap
                sumSq += lap * lap
            }
        }
        let mean = sum / max(1, innerCount)
        let variance = max(0, (sumSq / max(1, innerCount)) - mean * mean)

        return (hash, variance)
    }

    @inline(__always)
    public static func hammingDistance(_ a: UInt64, _ b: UInt64) -> Int {
        (a ^ b).nonzeroBitCount
    }

    public static func trashPhotos(_ items: [SimilarPhotoItem]) -> SimilarPhotoTrashSummary {
        let fm = FileManager.default
        var removedCount = 0
        var freedBytes: UInt64 = 0
        var failedPaths: [String] = []
        var trashedItems: [TrashedItem] = []

        for item in items {
            guard PathSafetyGuard.isSafeUserPath(item.path) else {
                failedPaths.append(item.path)
                continue
            }
            let url = URL(fileURLWithPath: item.path)
            do {
                var resultingURL: NSURL?
                try fm.trashItem(at: url, resultingItemURL: &resultingURL)
                if let trashedPath = resultingURL?.path {
                    trashedItems.append(TrashedItem(originalPath: item.path, trashedPath: trashedPath))
                }
                removedCount += 1
                freedBytes &+= item.sizeBytes
            } catch {
                failedPaths.append(item.path)
            }
        }

        return SimilarPhotoTrashSummary(
            removedCount: removedCount,
            freedBytes: freedBytes,
            failedPaths: failedPaths,
            trashedItems: trashedItems
        )
    }

    // MARK: - Internals

    private struct ImageCandidate {
        let path: String
        let sizeBytes: UInt64
        let modifiedDate: Date
    }

    private static func collectImageFiles(roots: [String], minSizeBytes: UInt64) -> [ImageCandidate] {
        var results: [ImageCandidate] = []

        for root in roots {
            let cPath = strdup(root)
            defer { free(cPath) }
            var paths: [UnsafeMutablePointer<CChar>?] = [cPath, nil]

            guard let fts = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR | FTS_XDEV, nil) else {
                continue
            }
            defer { fts_close(fts) }

            while let entryPtr = fts_read(fts) {
                if Task.isCancelled { break }
                let entry = entryPtr.pointee
                let info = Int32(entry.fts_info)

                if info == FTS_D {
                    if entry.fts_level >= 1, let pathPtr = entry.fts_path {
                        let fullPath = String(cString: pathPtr)
                        let name = (fullPath as NSString).lastPathComponent
                        let ext = (name as NSString).pathExtension.lowercased()
                        if name.hasPrefix(".") || skippedDirectoryNames.contains(name) || skippedBundleExtensions.contains(ext) {
                            fts_set(fts, entryPtr, FTS_SKIP)
                            continue
                        }
                    }
                    continue
                }

                guard info == FTS_F, let pathPtr = entry.fts_path, let statPtr = entry.fts_statp else {
                    continue
                }

                let fullPath = String(cString: pathPtr)
                let name = (fullPath as NSString).lastPathComponent
                if name.hasPrefix(".") { continue }

                let ext = (name as NSString).pathExtension.lowercased()
                guard supportedExtensions.contains(ext) else { continue }

                let st = statPtr.pointee
                let size = UInt64(max(0, st.st_size))
                guard size >= minSizeBytes else { continue }

                let mtime = Date(timeIntervalSince1970: TimeInterval(st.st_mtimespec.tv_sec))
                results.append(ImageCandidate(path: fullPath, sizeBytes: size, modifiedDate: mtime))
            }
        }

        return results
    }

    private static func analyzeImage(_ candidate: ImageCandidate) -> SimilarPhotoItem? {
        let url = URL(fileURLWithPath: candidate.path)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }

        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = props?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = props?[kCGImagePropertyPixelHeight] as? Int ?? 0

        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 128,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: false,
        ]
        guard let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            return nil
        }

        let (dHash, sharpness) = computePerceptualFingerprint(from: thumb)
        return SimilarPhotoItem(
            path: candidate.path,
            sizeBytes: candidate.sizeBytes,
            pixelWidth: width > 0 ? width : thumb.width,
            pixelHeight: height > 0 ? height : thumb.height,
            sharpnessScore: sharpness,
            dHash: dHash,
            modifiedDate: candidate.modifiedDate
        )
    }

    static func clusterPhotos(_ items: [SimilarPhotoItem], maxHammingDistance: Int) -> [SimilarPhotoGroup] {
        let n = items.count
        guard n > 1 else { return [] }

        var parent = Array(0..<n)
        func find(_ x: Int) -> Int {
            var cur = x
            while parent[cur] != cur {
                parent[cur] = parent[parent[cur]]
                cur = parent[cur]
            }
            return cur
        }
        func union(_ a: Int, _ b: Int) {
            let ra = find(a)
            let rb = find(b)
            if ra != rb { parent[ra] = rb }
        }

        var pairDistances: [Int: [Int]] = [:]

        for i in 0..<(n - 1) {
            let hi = items[i].dHash
            for j in (i + 1)..<n {
                let dist = hammingDistance(hi, items[j].dHash)
                if dist <= maxHammingDistance {
                    union(i, j)
                    pairDistances[i, default: []].append(dist)
                }
            }
        }

        var buckets: [Int: [Int]] = [:]
        for i in 0..<n {
            buckets[find(i), default: []].append(i)
        }

        var groups: [SimilarPhotoGroup] = []
        for (_, indices) in buckets where indices.count > 1 {
            let photos = indices.map { items[$0] }
            let dists = indices.flatMap { pairDistances[$0] ?? [] }
            let avgDist = dists.isEmpty ? 0.0 : Double(dists.reduce(0, +)) / Double(dists.count)
            let simPercent = max(50, min(100, Int(((64.0 - avgDist) / 64.0 * 100.0).rounded())))

            let groupID = photos.map(\.path).sorted().first ?? UUID().uuidString
            var group = SimilarPhotoGroup(id: groupID, similarityPercent: simPercent, photos: photos)
            group.selectBestShotToKeep()
            groups.append(group)
        }

        sortGroups(&groups)
        return groups
    }

    /// Largest reclaimable space first, then the bigger group.
    static func sortGroups(_ groups: inout [SimilarPhotoGroup]) {
        groups.sort { lhs, rhs in
            if lhs.reclaimableBytes == rhs.reclaimableBytes {
                return lhs.photos.count > rhs.photos.count
            }
            return lhs.reclaimableBytes > rhs.reclaimableBytes
        }
    }
}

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
        let result = fingerprint(from: image)
        return (result.dHash, result.sharpness)
    }

    /// Below this spread of gray levels (out of 255) an image is a flat fill: a solid color, a blank
    /// page or a fully transparent PNG. Such images all hash alike without looking alike, so they
    /// are left out instead of piling up into one huge "similar" group.
    static let minimumContrast = 8

    /// The dHash and sharpness, plus the spread between the darkest and lightest gray level.
    static func fingerprint(from image: CGImage) -> (dHash: UInt64, sharpness: Double, contrast: Int) {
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

        var darkest: UInt8 = 255
        var lightest: UInt8 = 0
        for value in small {
            darkest = min(darkest, value)
            lightest = max(lightest, value)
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

        return (hash, variance, Int(lightest) - Int(darkest))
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

        let (dHash, sharpness, contrast) = fingerprint(from: thumb)
        guard contrast >= minimumContrast else { return nil }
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

    /// Groups photos whose hashes lie within `maxHammingDistance` of a group's first photo.
    ///
    /// Each group is measured against one anchor rather than chained photo to photo, so a run of
    /// slightly different pictures cannot snowball into one group of thousands. Photos with the
    /// very same hash are compared once, and nothing is kept per pair, so memory stays linear in
    /// the number of photos. Returns no groups if the task is cancelled midway.
    static func clusterPhotos(_ items: [SimilarPhotoItem], maxHammingDistance: Int) -> [SimilarPhotoGroup] {
        guard items.count > 1 else { return [] }

        var membersByHash: [UInt64: [Int]] = [:]
        for (index, item) in items.enumerated() {
            membersByHash[item.dHash, default: []].append(index)
        }
        // Bigger sets of identical hashes go first so they anchor their groups.
        let entries = membersByHash.sorted { lhs, rhs in
            lhs.value.count != rhs.value.count ? lhs.value.count > rhs.value.count : lhs.key < rhs.key
        }
        let hashes = entries.map(\.key)
        let photoCounts = entries.map(\.value.count)

        // Entry indices for each group (anchor first) and the summed distance of its photos to the anchor.
        var clusters: [(entries: [Int], distanceSum: Int)] = []
        var cancelled = false
        var remaining = Array(hashes.indices)
        var remainingCount = remaining.count

        remaining.withUnsafeMutableBufferPointer { rest in
            hashes.withUnsafeBufferPointer { hash in
                while remainingCount > 0 {
                    if Task.isCancelled {
                        cancelled = true
                        return
                    }
                    let anchor = rest[0]
                    let anchorHash = hash[anchor]
                    var members = [anchor]
                    var distanceSum = 0
                    var kept = 0
                    for slot in 1..<remainingCount {
                        let candidate = rest[slot]
                        let distance = (anchorHash ^ hash[candidate]).nonzeroBitCount
                        if distance <= maxHammingDistance {
                            members.append(candidate)
                            distanceSum += distance * photoCounts[candidate]
                        } else {
                            rest[kept] = candidate
                            kept += 1
                        }
                    }
                    remainingCount = kept
                    clusters.append((members, distanceSum))
                }
            }
        }
        if cancelled { return [] }

        var groups: [SimilarPhotoGroup] = []
        for cluster in clusters {
            let photos = cluster.entries.flatMap { entries[$0].value.map { items[$0] } }
            guard photos.count > 1 else { continue }
            let avgDist = Double(cluster.distanceSum) / Double(photos.count - 1)
            let simPercent = max(50, min(100, Int(((64.0 - avgDist) / 64.0 * 100.0).rounded())))

            let groupID = photos.lazy.map(\.path).min() ?? UUID().uuidString
            var group = SimilarPhotoGroup(id: groupID, similarityPercent: simPercent, photos: photos)
            group.selectBestShotToKeep()
            groups.append(group)
        }

        groups.sort { lhs, rhs in
            if lhs.reclaimableBytes == rhs.reclaimableBytes {
                return lhs.photos.count > rhs.photos.count
            }
            return lhs.reclaimableBytes > rhs.reclaimableBytes
        }

        return groups
    }
}

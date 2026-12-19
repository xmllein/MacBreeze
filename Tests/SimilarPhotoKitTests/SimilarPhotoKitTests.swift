import CoreGraphics
import Foundation
import ImageIO
@testable import SimilarPhotoKit
import UniformTypeIdentifiers
import XCTest

final class SimilarPhotoKitTests: XCTestCase {
    private func writeGradientPNG(
        to url: URL,
        width: Int,
        height: Int,
        invert: Bool,
        noiseByte: UInt8 = 0
    ) throws {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let idx = (y * width + x) * 4
                let gx = UInt8((x * 255) / max(1, width - 1))
                let gy = UInt8((y * 255) / max(1, height - 1))
                let r = invert ? (255 &- gx) : gx
                let g = invert ? (255 &- gy) : gy
                let b = ((x + y) % 2 == 0) ? noiseByte : 40
                pixels[idx] = r
                pixels[idx + 1] = g
                pixels[idx + 2] = b
                pixels[idx + 3] = 255
            }
        }
        guard let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ),
              let cgImage = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else {
            XCTFail("Failed to create test PNG")
            return
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }

    private func writeSolidPNG(to url: URL, gray: UInt8, alpha: UInt8) throws {
        let width = 200
        let height = 150
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for idx in stride(from: 0, to: pixels.count, by: 4) {
            let premultiplied = UInt8((Int(gray) * Int(alpha)) / 255)
            pixels[idx] = premultiplied
            pixels[idx + 1] = premultiplied
            pixels[idx + 2] = premultiplied
            pixels[idx + 3] = alpha
        }
        guard let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ),
              let cgImage = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)
        else {
            XCTFail("Failed to create test PNG")
            return
        }
        CGImageDestinationAddImage(dest, cgImage, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }

    private func item(_ name: String, hash: UInt64) -> SimilarPhotoItem {
        SimilarPhotoItem(
            path: "/tmp/\(name).png",
            sizeBytes: 1_000,
            pixelWidth: 100,
            pixelHeight: 100,
            sharpnessScore: 10,
            dHash: hash,
            modifiedDate: Date(timeIntervalSince1970: 0)
        )
    }

    func testFlatAndTransparentImagesAreNotGrouped() async throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("SimilarPhotoKitTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        try writeSolidPNG(to: tmp.appendingPathComponent("white.png"), gray: 255, alpha: 255)
        try writeSolidPNG(to: tmp.appendingPathComponent("grey.png"), gray: 128, alpha: 255)
        try writeSolidPNG(to: tmp.appendingPathComponent("clear_1.png"), gray: 0, alpha: 0)
        try writeSolidPNG(to: tmp.appendingPathComponent("clear_2.png"), gray: 0, alpha: 0)

        let scanner = SimilarPhotoScanner(scanRoots: [tmp.path], sensitivity: .loose, minSizeBytes: 1)
        var finished: SimilarPhotoScanProgress?
        for await progress in scanner.scan() where progress.isFinished {
            finished = progress
        }

        XCTAssertEqual(finished?.totalCandidates, 4)
        XCTAssertEqual(finished?.groups.isEmpty, true)
    }

    func testClusteringMeasuresAgainstAnchorInsteadOfChaining() {
        // Each hash is 4 bits from the one before it, so linking neighbour to neighbour would chain
        // all five into one group even though the ends are 16 bits apart.
        let items = [
            item("a", hash: 0x0),
            item("b", hash: 0xF),
            item("c", hash: 0xFF),
            item("d", hash: 0xFFF),
            item("e", hash: 0xFFFF),
        ]
        let groups = SimilarPhotoScanner.clusterPhotos(items, maxHammingDistance: 5)

        XCTAssertEqual(groups.map(\.photos.count).sorted(), [2, 2])
        for group in groups {
            let hashes = group.photos.map(\.dHash)
            let spread = SimilarPhotoScanner.hammingDistance(hashes.min()!, hashes.max()!)
            XCTAssertLessThanOrEqual(spread, 5)
        }
    }

    func testClusteringHandlesLargeSetsOfIdenticalHashes() {
        var items = (0..<3_000).map { item("same_\($0)", hash: 0xDEAD_BEEF) }
        items += (0..<3_000).map { item("other_\($0)", hash: UInt64($0) &* 0x9E37_79B9_7F4A_7C15) }

        let groups = SimilarPhotoScanner.clusterPhotos(items, maxHammingDistance: 10)

        let sameIDs = Set(items.prefix(3_000).map(\.id))
        let sameGroup = groups.first { group in group.photos.contains { sameIDs.contains($0.id) } }
        XCTAssertTrue(sameIDs.isSubset(of: Set(sameGroup?.photos.map(\.id) ?? [])))
        XCTAssertEqual(sameGroup?.similarityPercent, 100)

        // Every photo lands in at most one group.
        let grouped = groups.flatMap { $0.photos.map(\.id) }
        XCTAssertEqual(Set(grouped).count, grouped.count)
    }

    func testScannerGroupsSimilarPhotosAndSelectsHigherResolutionBestShot() async throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("SimilarPhotoKitTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let highRes = tmp.appendingPathComponent("burst_hd.png")
        let lowRes = tmp.appendingPathComponent("burst_small.png")
        let distinct = tmp.appendingPathComponent("different_scene.png")

        try writeGradientPNG(to: highRes, width: 320, height: 240, invert: false, noiseByte: 120)
        try writeGradientPNG(to: lowRes, width: 160, height: 120, invert: false, noiseByte: 125)
        try writeGradientPNG(to: distinct, width: 320, height: 240, invert: true, noiseByte: 10)

        let scanner = SimilarPhotoScanner(scanRoots: [tmp.path], sensitivity: .balanced, minSizeBytes: 128)
        var groups: [SimilarPhotoGroup] = []
        for await progress in scanner.scan() where progress.isFinished {
            groups = progress.groups
        }

        XCTAssertEqual(groups.count, 1)
        let group = try XCTUnwrap(groups.first)
        XCTAssertEqual(group.photos.count, 2)
        XCTAssertGreaterThanOrEqual(group.similarityPercent, 90)

        let kept = group.photos.first(where: { $0.isRecommendedKeep })
        XCTAssertEqual(kept?.path, highRes.path)
        XCTAssertEqual(kept?.isSelected, false)

        let selected = group.photos.filter(\.isSelected)
        XCTAssertEqual(selected.count, 1)
        XCTAssertEqual(selected.first?.path, lowRes.path)
    }
}

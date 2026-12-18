import CoreGraphics
import Foundation
import ImageIO
import SimilarPhotoKit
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

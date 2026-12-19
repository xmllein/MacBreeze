import CoreGraphics
import Foundation
import Photos
@testable import SimilarPhotoKit
import XCTest

/// A photo library made of generated images, so the library scan can be tested without the
/// real *照片* library or its permission prompt.
private final class FakeLibrarySource: PhotoLibrarySource, @unchecked Sendable {
    let assets: [PhotoLibraryAsset]
    private let images: [String: CGImage]
    private let infos: [String: PhotoLibraryResourceInfo]
    private let lock = NSLock()
    private var lookups: [String] = []

    init(assets: [PhotoLibraryAsset], images: [String: CGImage], infos: [String: PhotoLibraryResourceInfo]) {
        self.assets = assets
        self.images = images
        self.infos = infos
    }

    var resourceLookups: [String] {
        lock.lock()
        defer { lock.unlock() }
        return lookups
    }

    func loadAssets() -> [PhotoLibraryAsset] { assets }

    func thumbnail(for asset: PhotoLibraryAsset, maxPixelSize: Int) -> CGImage? {
        images[asset.localIdentifier]
    }

    func resourceInfo(for asset: PhotoLibraryAsset) -> PhotoLibraryResourceInfo? {
        lock.lock()
        lookups.append(asset.localIdentifier)
        lock.unlock()
        return infos[asset.localIdentifier]
    }
}

final class PhotoLibrarySimilarScannerTests: XCTestCase {
    private func gradientImage(invert: Bool, noiseByte: UInt8, width: Int = 320, height: Int = 240) throws -> CGImage {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let idx = (y * width + x) * 4
                let gx = UInt8((x * 255) / max(1, width - 1))
                let gy = UInt8((y * 255) / max(1, height - 1))
                pixels[idx] = invert ? (255 &- gx) : gx
                pixels[idx + 1] = invert ? (255 &- gy) : gy
                pixels[idx + 2] = ((x + y) % 2 == 0) ? noiseByte : 40
                pixels[idx + 3] = 255
            }
        }
        let ctx = try XCTUnwrap(CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        return try XCTUnwrap(ctx.makeImage())
    }

    private func asset(_ id: String, _ width: Int, _ height: Int, index: Int, minutes: Double = 0) -> PhotoLibraryAsset {
        PhotoLibraryAsset(
            localIdentifier: id,
            pixelWidth: width,
            pixelHeight: height,
            creationDate: Date(timeIntervalSince1970: 1_700_000_000 + minutes * 60),
            index: index
        )
    }

    private func finishedGroups(_ scanner: PhotoLibrarySimilarScanner) async -> [SimilarPhotoGroup] {
        var groups: [SimilarPhotoGroup] = []
        for await progress in scanner.scan() where progress.isFinished {
            groups = progress.groups
        }
        return groups
    }

    func testGroupsSimilarLibraryPhotosAndKeepsTheHighestResolution() async throws {
        let source = FakeLibrarySource(
            assets: [
                asset("burst-big/L0/001", 4032, 3024, index: 0),
                asset("burst-small/L0/001", 1600, 1200, index: 1, minutes: 0.1),
                asset("other/L0/001", 4032, 3024, index: 2, minutes: 30),
            ],
            images: [
                "burst-big/L0/001": try gradientImage(invert: false, noiseByte: 120),
                "burst-small/L0/001": try gradientImage(invert: false, noiseByte: 125),
                "other/L0/001": try gradientImage(invert: true, noiseByte: 10),
            ],
            infos: [
                "burst-big/L0/001": PhotoLibraryResourceInfo(fileName: "IMG_0001.HEIC", sizeBytes: 3_000_000),
                "burst-small/L0/001": PhotoLibraryResourceInfo(fileName: "IMG_0002.HEIC", sizeBytes: 1_200_000),
                "other/L0/001": PhotoLibraryResourceInfo(fileName: "IMG_0100.HEIC", sizeBytes: 2_000_000),
            ]
        )

        let groups = await finishedGroups(PhotoLibrarySimilarScanner(source: source, sensitivity: .balanced))

        XCTAssertEqual(groups.count, 1)
        let group = try XCTUnwrap(groups.first)
        XCTAssertEqual(group.photos.count, 2)
        XCTAssertGreaterThanOrEqual(group.similarityPercent, 90)
        XCTAssertTrue(group.photos.allSatisfy(\.isLibraryAsset))

        let kept = try XCTUnwrap(group.photos.first(where: \.isRecommendedKeep))
        XCTAssertEqual(kept.libraryAssetID, "burst-big/L0/001")
        XCTAssertEqual(kept.path, SimilarPhotoItem.libraryPathPrefix + "burst-big/L0/001")
        XCTAssertEqual(kept.fileName, "IMG_0001.HEIC")
        XCTAssertEqual(kept.sizeBytes, 3_000_000)
        XCTAssertFalse(kept.isSelected)
        XCTAssertEqual(kept.resolutionText, "4032 × 3024")

        // Every group keeps one photo; the rest are selected for removal.
        let selected = group.photos.filter(\.isSelected)
        XCTAssertEqual(selected.map(\.libraryAssetID), ["burst-small/L0/001"])
        XCTAssertEqual(group.reclaimableBytes, 1_200_000)

        // Name and size are looked up only for photos that ended up in a group.
        XCTAssertEqual(Set(source.resourceLookups), ["burst-big/L0/001", "burst-small/L0/001"])
    }

    func testSkipsLibraryPhotosWithoutALocalThumbnail() async throws {
        let source = FakeLibrarySource(
            assets: [
                asset("local", 4032, 3024, index: 0),
                asset("cloud-only", 4032, 3024, index: 1),
            ],
            images: ["local": try gradientImage(invert: false, noiseByte: 120)],
            infos: [:]
        )

        let groups = await finishedGroups(PhotoLibrarySimilarScanner(source: source))

        XCTAssertTrue(groups.isEmpty)
        XCTAssertTrue(source.resourceLookups.isEmpty)
    }

    func testUnknownSizeLeavesSizeAtZeroAndKeepsDefaultName() async throws {
        let source = FakeLibrarySource(
            assets: [
                asset("a", 4032, 3024, index: 0),
                asset("b", 4032, 3024, index: 1),
            ],
            images: [
                "a": try gradientImage(invert: false, noiseByte: 120),
                "b": try gradientImage(invert: false, noiseByte: 120),
            ],
            infos: [:]
        )

        let groups = await finishedGroups(PhotoLibrarySimilarScanner(source: source, sensitivity: .strict))

        let group = try XCTUnwrap(groups.first)
        XCTAssertEqual(group.photos.count, 2)
        XCTAssertTrue(group.photos.allSatisfy { $0.sizeBytes == 0 && $0.fileName == "照片" })
        XCTAssertEqual(group.photos.filter(\.isRecommendedKeep).count, 1)
        XCTAssertEqual(group.photos.filter(\.isSelected).count, 1)
    }

    func testResourceInfoPicksTheKeptPhotoAgainAndResortsGroupsBySize() {
        func item(_ id: String) -> SimilarPhotoItem {
            SimilarPhotoItem(
                libraryAssetID: id,
                fileName: "",
                sizeBytes: 0,
                pixelWidth: 1000,
                pixelHeight: 1000,
                sharpnessScore: 100,
                dHash: 0,
                creationDate: Date(timeIntervalSince1970: 1_700_000_000)
            )
        }
        let small = SimilarPhotoGroup(id: "small", similarityPercent: 98, photos: [item("s1"), item("s2")])
        let large = SimilarPhotoGroup(id: "large", similarityPercent: 98, photos: [item("l1"), item("l2")])
        let sizes: [String: UInt64] = ["s1": 10, "s2": 20, "l1": 5_000, "l2": 4_000]

        let result = PhotoLibrarySimilarScanner.addResourceInfo(to: [small, large]) { id in
            PhotoLibraryResourceInfo(fileName: "\(id).jpg", sizeBytes: sizes[id])
        }

        XCTAssertEqual(result.map(\.id), ["large", "small"])
        // Equal resolution and sharpness: the larger original is kept.
        XCTAssertEqual(result[0].photos.first(where: \.isRecommendedKeep)?.libraryAssetID, "l1")
        XCTAssertEqual(result[0].reclaimableBytes, 4_000)
        XCTAssertEqual(result[1].photos.first(where: \.isRecommendedKeep)?.libraryAssetID, "s2")
        XCTAssertEqual(result[1].photos.first(where: \.isSelected)?.fileName, "s1.jpg")
    }

    func testLibraryAndFilePhotosAreToldApart() {
        let file = SimilarPhotoItem(
            path: "/Users/me/Pictures/a.jpg",
            sizeBytes: 1,
            pixelWidth: 1,
            pixelHeight: 1,
            sharpnessScore: 0,
            dHash: 0,
            modifiedDate: Date()
        )
        let library = SimilarPhotoItem(
            libraryAssetID: "ABC/L0/001",
            fileName: "IMG_1.JPG",
            sizeBytes: 1,
            pixelWidth: 1,
            pixelHeight: 1,
            sharpnessScore: 0,
            dHash: 0,
            creationDate: Date()
        )
        XCTAssertEqual(file.origin, .file)
        XCTAssertNil(file.libraryAssetID)
        XCTAssertEqual(library.origin, .photoLibrary(localIdentifier: "ABC/L0/001"))
        XCTAssertNotEqual(file.id, library.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: library.path))
    }

    func testAccessStateFromAuthorizationStatus() {
        XCTAssertEqual(PhotoLibraryAccessState(PHAuthorizationStatus.notDetermined), .notDetermined)
        XCTAssertEqual(PhotoLibraryAccessState(PHAuthorizationStatus.authorized), .authorized)
        XCTAssertEqual(PhotoLibraryAccessState(PHAuthorizationStatus.limited), .limited)
        XCTAssertEqual(PhotoLibraryAccessState(PHAuthorizationStatus.denied), .denied)
        XCTAssertEqual(PhotoLibraryAccessState(PHAuthorizationStatus.restricted), .restricted)
        XCTAssertTrue(PhotoLibraryAccessState.authorized.canRead)
        XCTAssertTrue(PhotoLibraryAccessState.limited.canRead)
        XCTAssertFalse(PhotoLibraryAccessState.denied.canRead)
        XCTAssertFalse(PhotoLibraryAccessState.missingUsageDescription.canRead)
    }
}

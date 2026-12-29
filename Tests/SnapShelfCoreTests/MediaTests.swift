import AVFoundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import SnapShelfCore

/// Caption burning, metadata and face alignment on generated media.
final class MediaTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("snapshelf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    /// `paint` uses a top-left origin.
    private func image(_ width: Int, _ height: Int, _ paint: [(CGColor, CGRect)]) -> CGImage {
        let c = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for (color, r) in paint {
            c.setFillColor(color)
            c.fill(CGRect(x: r.minX, y: CGFloat(height) - r.maxY, width: r.width, height: r.height))
        }
        return c.makeImage()!
    }

    private func write(_ image: CGImage, _ name: String, _ type: UTType) throws -> URL {
        let url = folder.appendingPathComponent(name)
        let destination = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    /// (r, g, b) at a top-left based position.
    private func pixel(_ image: CGImage, _ x: Int, _ y: Int) -> (Int, Int, Int) {
        var data = [UInt8](repeating: 0, count: 4)
        data.withUnsafeMutableBytes { buffer in
            let c = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.draw(image, in: CGRect(x: -x, y: y + 1 - image.height, width: image.width, height: image.height))
        }
        return (Int(data[0]), Int(data[1]), Int(data[2]))
    }

    private let blue = CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)
    private let red = CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)

    private func video(_ name: String) async throws -> URL {
        let url = folder.appendingPathComponent(name)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 160, AVVideoHeightKey: 320])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 160, kCVPixelBufferHeightKey as String: 320])
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<15 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(nanoseconds: 5_000_000) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            CVPixelBufferLockBaseAddress(buffer!, [])
            let base = CVPixelBufferGetBaseAddress(buffer!)!.assumingMemoryBound(to: UInt8.self)
            for i in 0..<(CVPixelBufferGetBytesPerRow(buffer!) * 320) { base[i] = i % 4 == 0 || i % 4 == 3 ? 255 : 0 }  // blue
            CVPixelBufferUnlockBaseAddress(buffer!, [])
            XCTAssertTrue(adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 15)))
        }
        input.markAsFinished()
        await writer.finishWriting()
        return url
    }

    func testExportBurnsCaptionsTheRightWayUpAndWritesMetadata() async throws {
        let source = folder.appendingPathComponent("source")
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let photo = try write(image(160, 320, [(blue, CGRect(x: 0, y: 0, width: 160, height: 320))]),
                              "source/p.jpg", .jpeg)
        // Red across the top quarter only.
        let overlay = try write(image(160, 320, [(red, CGRect(x: 0, y: 0, width: 160, height: 80))]),
                                "source/o.png", .png)
        let clip = try await video("source/v.mp4")

        var catalog = Catalog()
        catalog.sourceRoot = source.path
        for (id, kind, main) in [("p", MediaKind.photo, photo), ("v", MediaKind.video, clip)] {
            var item = MediaItem(id: id, kind: kind, mainPath: main.path, overlayPath: overlay.path,
                                 date: Date(timeIntervalSince1970: kind == .photo ? 1_700_000_000 : 1_700_100_000))
            item.location = Coordinate(latitude: 40.7, longitude: -74.0)
            catalog.items.append(item)
        }
        let album = Album(name: "Trip")
        catalog.albums = [album]
        catalog.items[0].albumIDs = [album.id]

        let out = folder.appendingPathComponent("out")
        let exporter = Exporter(cities: CityIndex(tsv: "New York\t40.71\t-74.0\tUS\tAmerica/New_York"))
        let report = try await exporter.export(catalog, options: .init(destination: out)) { _, _ in }
        XCTAssertEqual(report.failures, [])

        let exportedPhoto = out.appendingPathComponent("2023/11/2023-11-14_17-13-20.jpg")
        let exportedVideo = out.appendingPathComponent("2023/11/2023-11-15_21-00-00.mp4")
        for url in [exportedPhoto, exportedVideo,
                    out.appendingPathComponent("_originals/2023/11/2023-11-14_17-13-20.jpg"),
                    out.appendingPathComponent("Albums/Trip/2023-11-14_17-13-20.jpg")] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), url.path)
        }

        let still = try XCTUnwrap(Imaging.image(at: exportedPhoto, maxPixel: 320))
        let frame = try XCTUnwrap(Imaging.frame(Imaging.generator(for: exportedVideo, maxPixel: 320), at: 0.3))
        for picture in [still, frame] {
            XCTAssertGreaterThan(pixel(picture, 80, 20).0, 180, "caption should be at the top")
            XCTAssertGreaterThan(pixel(picture, 80, 300).2, 180, "bottom should stay blue")
        }

        let source1 = CGImageSourceCreateWithURL(exportedPhoto as CFURL, nil)!
        let properties = CGImageSourceCopyPropertiesAtIndex(source1, 0, nil) as! [CFString: Any]
        let exif = properties[kCGImagePropertyExifDictionary] as! [CFString: Any]
        XCTAssertEqual(exif[kCGImagePropertyExifDateTimeOriginal] as? String, "2023:11:14 17:13:20")
        let gps = properties[kCGImagePropertyGPSDictionary] as! [CFString: Any]
        XCTAssertEqual(gps[kCGImagePropertyGPSLongitudeRef] as? String, "W")

        let metadata = try await AVURLAsset(url: exportedVideo).load(.metadata)
        let values = await withTaskGroup(of: String?.self) { group in
            for entry in metadata { group.addTask { try? await entry.load(.stringValue) } }
            return await group.reduce(into: [String]()) { if let v = $1 { $0.append(v) } }
        }
        XCTAssertTrue(values.contains { $0.hasPrefix("+40.7000-074.0000") }, "\(values)")

        // Trashing an item removes the copy we made, and nothing from the source.
        catalog.items[0].status = .trashed
        let again = try await exporter.export(catalog, options: .init(destination: out)) { _, _ in }
        XCTAssertEqual(again.removed, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: exportedPhoto.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: photo.path))
    }

    func testRefusesToExportInsideTheSource() async {
        var catalog = Catalog()
        catalog.sourceRoot = folder.path
        do {
            _ = try await Exporter(cities: CityIndex(tsv: ""))
                .export(catalog, options: .init(destination: folder.appendingPathComponent("x"))) { _, _ in }
            XCTFail("expected an error")
        } catch {}
    }

    func testFaceCropMovesPointsOntoTheTemplate() throws {
        // Mark where the "eyes, nose, mouth" are, each in its own colour, scaled and shifted from the template.
        let points = FaceEngine.template.map { CGPoint(x: $0.x * 2 + 40, y: $0.y * 2 + 90) }
        let colors = [red, blue, CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1),
                      CGColor(srgbRed: 1, green: 1, blue: 0, alpha: 1), CGColor(srgbRed: 0, green: 1, blue: 1, alpha: 1)]
        let source = image(400, 500, zip(colors, points).map {
            ($0, CGRect(x: $1.x - 10, y: $1.y - 10, width: 20, height: 20))
        })
        let crop = try XCTUnwrap(FaceEngine.alignedCrop(source, points: points)?.makeImage())
        for (color, target) in zip(colors, FaceEngine.template) {
            let got = pixel(crop, Int(target.x), Int(target.y))
            let want = color.components!
            XCTAssertEqual(Double(got.0) / 255, Double(want[0]), accuracy: 0.2)
            XCTAssertEqual(Double(got.1) / 255, Double(want[1]), accuracy: 0.2)
            XCTAssertEqual(Double(got.2) / 255, Double(want[2]), accuracy: 0.2)
        }
    }
}

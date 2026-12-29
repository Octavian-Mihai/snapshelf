import AVFoundation
import ImageIO
import XCTest
@testable import SnapShelfCore

/// Opt-in checks against a real export. Nothing is read unless SNAPSHELF_TEST_EXPORT is set,
/// and the export is never written to.
///
///     SNAPSHELF_TEST_EXPORT=~/Downloads/export SNAPSHELF_TEST_OUTPUT=/tmp/out swift test
final class RealExportTests: XCTestCase {
    private var environment: [String: String] { ProcessInfo.processInfo.environment }

    private var repository: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    func testImportAnalyseExportAndFaces() async throws {
        guard let source = environment["SNAPSHELF_TEST_EXPORT"], let output = environment["SNAPSHELF_TEST_OUTPUT"] else {
            throw XCTSkip("Set SNAPSHELF_TEST_EXPORT and SNAPSHELF_TEST_OUTPUT to run")
        }
        let cities = CityIndex.load(from: repository.appendingPathComponent("Resources/cities.tsv"))
        var catalog = try Library.importExport(at: URL(fileURLWithPath: source), merging: Catalog())
        EventBuilder.rebuild(&catalog, cities: cities)
        let items = catalog.items
        print("photos \(items.filter { $0.kind == .photo }.count), videos \(items.filter { $0.kind == .video }.count), "
            + "captions \(items.filter { $0.overlayPath != nil }.count)")
        print("offset \(catalog.timeOffset ?? 0), dated from history \(items.filter { $0.dateSource == .history }.count), "
            + "approximate \(items.filter(\.approximate).count), located \(items.filter { $0.location != nil }.count), "
            + "missing \(catalog.missing.count), events \(catalog.events.count)")

        // A mixed sample: captioned and plain, photo and video.
        var sample: [MediaItem] = []
        for kind in [MediaKind.photo, .video] {
            for captioned in [true, false] {
                sample += items.filter { $0.kind == kind && ($0.overlayPath != nil) == captioned }.suffix(5)
            }
        }
        var small = catalog
        small.items = sample
        for i in small.items.indices { small.items[i].analysis = await Analyzer.analyze(small.items[i]) }
        XCTAssertTrue(small.items.allSatisfy { $0.analysis != nil })
        print("feature print length \(small.items[0].analysis!.featurePrint.count)")
        print("labels: \(small.items.prefix(6).map { $0.analysis!.labels.prefix(5).joined(separator: ",") })")

        let destination = URL(fileURLWithPath: output)
        let exporter = Exporter(cities: cities)
        let first = try await exporter.export(small, options: .init(destination: destination)) { _, _ in }
        XCTAssertEqual(first.failures, [])
        let second = try await exporter.export(small, options: .init(destination: destination)) { _, _ in }
        XCTAssertEqual(second.written, 0, "a repeat export should change nothing")
        print("wrote \(first.written), repeat skipped \(second.skipped)")

        let written = FileManager.default.enumerator(at: destination, includingPropertiesForKeys: nil)!
            .compactMap { $0 as? URL }.filter { ["jpg", "mp4"].contains($0.pathExtension) }
        var photosDated = 0, videosDated = 0, videosLocated = 0
        for url in written {
            if url.pathExtension == "jpg" {
                let source = CGImageSourceCreateWithURL(url as CFURL, nil)!
                let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as! [CFString: Any]
                if (p[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal] != nil { photosDated += 1 }
            } else {
                let metadata = try await AVURLAsset(url: url).load(.metadata)
                let keys = metadata.compactMap { $0.identifier?.rawValue.lowercased() }
                if keys.contains(where: { $0.contains("date") }) { videosDated += 1 }
                if keys.contains(where: { $0.contains("loc") || $0.contains("xyz") }) { videosLocated += 1 }
            }
        }
        let photos = written.filter { $0.pathExtension == "jpg" }.count
        print("files \(written.count): photos dated \(photosDated)/\(photos), videos dated \(videosDated), located \(videosLocated) of \(written.count - photos)")

        let engine = try FaceEngine(package: repository.appendingPathComponent("Resources/SFace.mlpackage"),
                                    cache: destination.appendingPathComponent(".models"))
        var library = FaceLibrary()
        let stride = max(1, items.count / Int(environment["SNAPSHELF_TEST_FACE_SAMPLE"] ?? "150")!)
        let started = Date()
        var looked = 0
        for i in Swift.stride(from: 0, to: items.count, by: stride) {
            library.faces += await engine.faces(in: items[i])
            looked += 1
        }
        FaceClustering.cluster(&library)
        print("faces \(library.faces.count) in \(looked) items, \(library.people.count) people, "
            + "\(Int(Date().timeIntervalSince(started)))s")
        XCTAssertFalse(library.faces.isEmpty)

        // Two faces in one photo are two people, so their similarity should be low.
        let stills = Set(items.filter { $0.kind == .photo }.map(\.id))
        var apart: [Float] = []
        for group in Dictionary(grouping: library.faces.filter { stills.contains($0.itemID) }, by: \.itemID).values {
            for (i, a) in group.enumerated() {
                for b in group.dropFirst(i + 1) { apart.append(similarity(a.embedding, b.embedding)) }
            }
        }
        let sizes = Dictionary(grouping: library.faces.compactMap(\.personID), by: { $0 }).values.map(\.count).sorted(by: >)
        apart.sort()
        if !apart.isEmpty {
            print("faces different pairs \(apart.count): median \(apart[apart.count / 2]), 95th \(apart[apart.count * 95 / 100])")
        }
        print("faces largest groups \(sizes.prefix(12)), groups of 3 or more \(sizes.filter { $0 >= 3 }.count)")
    }
}

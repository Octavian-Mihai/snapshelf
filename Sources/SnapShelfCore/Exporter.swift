import AVFoundation
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Writes the clean library. Only ever reads the source files.
public struct Exporter: Sendable {
    public struct Options: Sendable {
        public var destination: URL
        public var captions = true
        public var albumFolders = true
        public init(destination: URL) { self.destination = destination }
    }

    public struct Report: Sendable {
        public var written = 0
        public var skipped = 0
        public var removed = 0
        public var failures: [String] = []
    }

    struct Record: Codable, Equatable {
        var files: [String]
        var signature: String
    }

    static let manifestName = ".snapshelf-manifest.json"

    let cities: CityIndex
    public init(cities: CityIndex) { self.cities = cities }

    public func export(_ catalog: Catalog, options: Options,
                       progress: @Sendable @escaping (Int, Int) -> Void) async throws -> Report {
        let fm = FileManager.default
        let root = options.destination.standardizedFileURL
        let source = URL(fileURLWithPath: catalog.sourceRoot).standardizedFileURL
        if !catalog.sourceRoot.isEmpty, (root.path + "/").hasPrefix(source.path + "/") {
            throw CocoaError(.fileWriteNoPermission, userInfo: [
                NSLocalizedDescriptionKey: "Choose a folder outside your Snapchat export."])
        }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let manifestURL = root.appendingPathComponent(Self.manifestName)
        var manifest = (try? JSONDecoder().decode([String: Record].self, from: Data(contentsOf: manifestURL))) ?? [:]
        var report = Report()

        let kept = catalog.items.filter { $0.status != .trashed }.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
        let keptIDs = Set(kept.map(\.id))
        // Items trashed since the last export: move our own copies to the Trash.
        for (id, record) in manifest where !keptIDs.contains(id) {
            remove(record, in: root)
            manifest[id] = nil
            report.removed += 1
        }

        let events = Dictionary(catalog.events.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let albums = Dictionary(catalog.albums.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        var taken = Set(manifest.values.flatMap(\.files))

        for (index, item) in kept.enumerated() {
            if Task.isCancelled { break }
            progress(index, kept.count)
            let zone = cities.timeZone(for: item.location)
            let folder = Self.folder(for: item, event: item.eventID.flatMap { events[$0] }, zone: zone)
            let albumNames = options.albumFolders ? item.albumIDs.compactMap { albums[$0] }.sorted() : []
            let captioned = options.captions && item.overlayPath != nil
            let signature = [folder, albumNames.joined(separator: "|"), "\(captioned)",
                             "\(Int(item.date.timeIntervalSince1970))",
                             item.location.map { "\($0.latitude),\($0.longitude)" } ?? "-"].joined(separator: ";")
            if let record = manifest[item.id] {
                if record.signature == signature,
                   record.files.allSatisfy({ fm.fileExists(atPath: root.appendingPathComponent($0).path) }) {
                    report.skipped += 1
                    continue
                }
                remove(record, in: root)
                taken.subtract(record.files)
                manifest[item.id] = nil
            }

            var files: [String] = []
            do {
                let ext = item.url.pathExtension.lowercased()
                let stem = Self.stem(for: item.date, zone: zone)
                var main = "\(folder)/\(stem).\(ext)"
                var n = 2
                while taken.contains(main) || fm.fileExists(atPath: root.appendingPathComponent(main).path) {
                    main = "\(folder)/\(stem)-\(n).\(ext)"
                    n += 1
                }
                let mainURL = root.appendingPathComponent(main)
                try fm.createDirectory(at: mainURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                if captioned, let overlay = item.overlayURL {
                    try await write(item, overlay: overlay, to: mainURL, zone: zone)
                    files.append(main)
                    let original = "_originals/" + main
                    let originalURL = root.appendingPathComponent(original)
                    try fm.createDirectory(at: originalURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try? fm.removeItem(at: originalURL)
                    try await write(item, overlay: nil, to: originalURL, zone: zone)
                    files.append(original)
                } else {
                    try await write(item, overlay: nil, to: mainURL, zone: zone)
                    files.append(main)
                }
                for album in albumNames {
                    let linked = "Albums/\(Self.safe(album))/\((main as NSString).lastPathComponent)"
                    let linkURL = root.appendingPathComponent(linked)
                    try fm.createDirectory(at: linkURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                    if !fm.fileExists(atPath: linkURL.path) {
                        // Hard link: the album takes no extra space. Copy where the disk can't link.
                        do { try fm.linkItem(at: mainURL, to: linkURL) }
                        catch { try fm.copyItem(at: mainURL, to: linkURL) }
                        files.append(linked)
                    }
                }
                taken.formUnion(files)
                manifest[item.id] = Record(files: files, signature: signature)
                report.written += 1
            } catch {
                for file in files { try? fm.removeItem(at: root.appendingPathComponent(file)) }
                report.failures.append("\(item.url.lastPathComponent): \(error.localizedDescription)")
            }
            if index % 50 == 0 { try? JSONEncoder().encode(manifest).write(to: manifestURL, options: .atomic) }
        }
        try JSONEncoder().encode(manifest).write(to: manifestURL, options: .atomic)
        progress(kept.count, kept.count)
        return report
    }

    private func remove(_ record: Record, in root: URL) {
        let fm = FileManager.default
        for file in record.files {
            let url = root.appendingPathComponent(file)
            if (try? fm.trashItem(at: url, resultingItemURL: nil)) == nil { try? fm.removeItem(at: url) }
        }
    }

    // MARK: Naming

    static func folder(for item: MediaItem, event: String?, zone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let c = calendar.dateComponents([.year, .month], from: item.date)
        let year = String(format: "%04d", c.year ?? 0)
        if let event { return "\(year)/\(safe(event))" }
        return "\(year)/" + String(format: "%02d", c.month ?? 0)
    }

    static func stem(for date: Date, zone: TimeZone) -> String {
        format(date, "yyyy-MM-dd_HH-mm-ss", zone)
    }

    static func safe(_ name: String) -> String {
        var s = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasPrefix(".") { s.removeFirst() }
        return s.isEmpty ? "Untitled" : String(s.prefix(80))
    }

    private static func format(_ date: Date, _ pattern: String, _ zone: TimeZone) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = zone
        f.dateFormat = pattern
        return f.string(from: date)
    }

    // MARK: Writing

    private func write(_ item: MediaItem, overlay: URL?, to url: URL, zone: TimeZone) async throws {
        do {
            if item.kind == .photo {
                try writePhoto(item, overlay: overlay, to: url, zone: zone)
            } else {
                try await writeVideo(item, overlay: overlay, to: url)
            }
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw error
        }
        try FileManager.default.setAttributes([.creationDate: item.date, .modificationDate: item.date],
                                              ofItemAtPath: url.path)
    }

    private struct WriteError: LocalizedError {
        let errorDescription: String?
    }

    private func exifProperties(_ item: MediaItem, zone: TimeZone) -> [CFString: Any] {
        let stamp = Self.format(item.date, "yyyy:MM:dd HH:mm:ss", zone)
        let offset = Self.format(item.date, "xxx", zone)
        var properties: [CFString: Any] = [
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifDateTimeOriginal: stamp,
                kCGImagePropertyExifDateTimeDigitized: stamp,
                kCGImagePropertyExifOffsetTimeOriginal: offset,
            ],
            kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFDateTime: stamp],
        ]
        if let l = item.location {
            properties[kCGImagePropertyGPSDictionary] = [
                kCGImagePropertyGPSLatitude: abs(l.latitude),
                kCGImagePropertyGPSLatitudeRef: l.latitude >= 0 ? "N" : "S",
                kCGImagePropertyGPSLongitude: abs(l.longitude),
                kCGImagePropertyGPSLongitudeRef: l.longitude >= 0 ? "E" : "W",
            ]
        }
        return properties
    }

    private func writePhoto(_ item: MediaItem, overlay: URL?, to url: URL, zone: TimeZone) throws {
        guard let source = CGImageSourceCreateWithURL(item.url as CFURL, nil),
              let type = CGImageSourceGetType(source) else {
            throw WriteError(errorDescription: "Unreadable photo")
        }
        var properties = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
        for (key, value) in exifProperties(item, zone: zone) {
            let existing = properties[key] as? [CFString: Any] ?? [:]
            properties[key] = existing.merging(value as! [CFString: Any]) { _, new in new }
        }
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, type, 1, nil) else {
            throw WriteError(errorDescription: "Can't write to destination")
        }
        if let overlay {
            let size = max(properties[kCGImagePropertyPixelWidth] as? Int ?? 0,
                           properties[kCGImagePropertyPixelHeight] as? Int ?? 0)
            guard let base = Imaging.image(at: item.url, maxPixel: size),
                  let layer = Imaging.image(at: overlay, maxPixel: size),
                  let merged = Imaging.composite(base, overlay: layer) else {
                throw WriteError(errorDescription: "Unreadable caption layer")
            }
            // The pixels are already upright.
            properties[kCGImagePropertyOrientation] = 1
            if var tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
                tiff[kCGImagePropertyTIFFOrientation] = 1
                properties[kCGImagePropertyTIFFDictionary] = tiff
            }
            properties[kCGImageDestinationLossyCompressionQuality] = 0.95
            CGImageDestinationAddImage(destination, merged, properties as CFDictionary)
        } else {
            CGImageDestinationAddImageFromSource(destination, source, 0, properties as CFDictionary)
        }
        guard CGImageDestinationFinalize(destination) else {
            throw WriteError(errorDescription: "Writing the photo failed")
        }
    }

    private func metadata(_ item: MediaItem) -> [AVMetadataItem] {
        func make(_ identifier: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
            let m = AVMutableMetadataItem()
            m.identifier = identifier
            m.value = value as NSString
            m.dataType = kCMMetadataBaseDataType_UTF8 as String
            return m
        }
        let date = ISO8601DateFormatter().string(from: item.date)
        var result = [make(.commonIdentifierCreationDate, date), make(.quickTimeMetadataCreationDate, date)]
        if let l = item.location {
            let iso = String(format: "%+08.4f%+09.4f/", l.latitude, l.longitude)
            result += [make(.commonIdentifierLocation, iso), make(.quickTimeMetadataLocationISO6709, iso),
                       make(.quickTimeUserDataLocationISO6709, iso)]
        }
        return result
    }

    private func writeVideo(_ item: MediaItem, overlay: URL?, to url: URL) async throws {
        let asset = AVURLAsset(url: item.url)
        let preset = overlay == nil ? AVAssetExportPresetPassthrough : AVAssetExportPresetHighestQuality
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw WriteError(errorDescription: "Unreadable video")
        }
        if let overlay {
            guard let layer = CIImage(contentsOf: overlay, options: [.applyOrientationProperty: true]) else {
                throw WriteError(errorDescription: "Unreadable caption layer")
            }
            session.videoComposition = AVVideoComposition(asset: asset) { request in
                let frame = request.sourceImage.extent
                let scaled = layer.transformed(by: CGAffineTransform(
                    scaleX: frame.width / layer.extent.width, y: frame.height / layer.extent.height))
                    .transformed(by: CGAffineTransform(translationX: frame.minX, y: frame.minY))
                request.finish(with: scaled.composited(over: request.sourceImage).cropped(to: frame), context: nil)
            }
        }
        session.outputURL = url
        session.outputFileType = url.pathExtension.lowercased() == "mov" ? .mov : .mp4
        session.metadata = metadata(item)
        await session.export()
        guard session.status == .completed else {
            throw session.error ?? WriteError(errorDescription: "Writing the video failed")
        }
    }
}

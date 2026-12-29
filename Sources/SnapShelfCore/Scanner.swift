import Foundation

public struct ScannedFile: Sendable {
    public var id: String
    public var kind: MediaKind
    public var main: URL
    public var overlay: URL?
    public var modified: Date
    /// The "YYYY-MM-DD" prefix of the file name (a UTC day).
    public var day: String
    public init(id: String, kind: MediaKind, main: URL, overlay: URL? = nil, modified: Date, day: String) {
        self.id = id
        self.kind = kind
        self.main = main
        self.overlay = overlay
        self.modified = modified
        self.day = day
    }
}

public struct ScanResult: Sendable {
    public var files: [ScannedFile]
    public var historyURL: URL?
}

/// Walks an export folder (any number of `memories*` subfolders) for media.
public enum Scanner {
    public static func scan(_ root: URL) -> ScanResult {
        var mains: [String: (URL, Date, MediaKind)] = [:]
        var overlays: [String: URL] = [:]
        var history: URL?
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys,
                                                    options: [.skipsHiddenFiles])
        while let url = walker?.nextObject() as? URL {
            let name = url.lastPathComponent
            if name == "memories_history.json" { history = url; continue }
            guard let parsed = parseName(name) else { continue }
            if parsed.isOverlay {
                overlays[parsed.id] = url
            } else {
                let values = try? url.resourceValues(forKeys: Set(keys))
                let kind: MediaKind = ["mp4", "mov"].contains(url.pathExtension.lowercased()) ? .video : .photo
                mains[parsed.id] = (url, values?.contentModificationDate ?? .distantPast, kind)
            }
        }
        let files = mains.map { id, value in
            ScannedFile(id: id, kind: value.2, main: value.0, overlay: overlays[id],
                        modified: value.1, day: String(id.prefix(10)))
        }.sorted { $0.id < $1.id }
        return ScanResult(files: files, historyURL: history)
    }

    /// "2023-08-24_<uuid>-main.jpg" -> ("2023-08-24_<uuid>", false)
    public static func parseName(_ name: String) -> (id: String, isOverlay: Bool)? {
        let ext = (name as NSString).pathExtension.lowercased()
        guard ["jpg", "jpeg", "png", "mp4", "mov"].contains(ext) else { return nil }
        let stem = (name as NSString).deletingPathExtension
        guard stem.range(of: #"^\d{4}-\d{2}-\d{2}_.+-(main|overlay)$"#, options: .regularExpression) != nil else {
            return nil
        }
        let isOverlay = stem.hasSuffix("-overlay")
        return (String(stem.dropLast(isOverlay ? 8 : 5)), isOverlay)
    }
}

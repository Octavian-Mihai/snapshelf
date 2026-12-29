import Foundation

public enum ImportError: LocalizedError {
    case noMedia
    public var errorDescription: String? {
        "No Snapchat Memories files were found. Choose the folder that contains your unzipped export."
    }
}

public enum Library {
    /// Scans an export and merges it with any earlier review work.
    public static func importExport(at root: URL, merging old: Catalog) throws -> Catalog {
        let scan = Scanner.scan(root)
        guard !scan.files.isEmpty else { throw ImportError.noMedia }
        let history = try scan.historyURL.map { try HistoryParser.parse(Data(contentsOf: $0)) } ?? []
        let result = Matcher.match(files: scan.files, history: history)
        var catalog = old
        let previous = Dictionary(old.items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        catalog.items = result.items.map { item in
            guard let kept = previous[item.id] else { return item }
            var merged = item
            merged.status = kept.status
            merged.favorite = kept.favorite
            merged.albumIDs = kept.albumIDs
            merged.eventID = kept.eventID
            merged.analysis = kept.analysis
            merged.facesScanned = kept.facesScanned
            return merged
        }.sorted { $0.date < $1.date }
        catalog.sourceRoot = root.path
        catalog.missing = result.missing
        catalog.timeOffset = result.offset
        return catalog
    }
}

/// JSON files in Application Support.
public struct CatalogStore: Sendable {
    public let directory: URL

    public init(directory: URL? = nil) {
        if let directory {
            self.directory = directory
        } else if let path = ProcessInfo.processInfo.environment["SNAPSHELF_DATA"] {
            self.directory = URL(fileURLWithPath: path)
        } else {
            self.directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("SnapShelf")
        }
    }

    public func load<T: Decodable>(_ type: T.Type, from name: String) throws -> T? {
        let url = directory.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(type, from: Data(contentsOf: url))
    }

    public func save<T: Encodable>(_ value: T, to name: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: directory.appendingPathComponent(name), options: .atomic)
    }
}

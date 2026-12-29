import Foundation

public enum MediaKind: String, Codable, Sendable { case photo, video }
public enum ReviewStatus: String, Codable, Sendable { case unreviewed, kept, trashed }
public enum DateSource: String, Codable, Sendable { case history, filename }

public struct Coordinate: Codable, Hashable, Sendable {
    public var latitude: Double
    public var longitude: Double
    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    /// Great-circle distance in kilometres.
    public func distance(to other: Coordinate) -> Double {
        let r = 6371.0, toRad = Double.pi / 180
        let dLat = (other.latitude - latitude) * toRad
        let dLon = (other.longitude - longitude) * toRad
        let a = sin(dLat / 2) * sin(dLat / 2)
            + cos(latitude * toRad) * cos(other.latitude * toRad) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * r * asin(min(1, a.squareRoot()))
    }
}

/// Results of the background analysis pass.
public struct Analysis: Codable, Hashable, Sendable {
    public var contentHash: String
    public var featurePrint: [Float]
    public var labels: [String]
    public var brightness: Double
    public var duration: Double?

    public init(contentHash: String, featurePrint: [Float], labels: [String], brightness: Double, duration: Double?) {
        self.contentHash = contentHash
        self.featurePrint = featurePrint
        self.labels = labels
        self.brightness = brightness
        self.duration = duration
    }
}

public struct MediaItem: Codable, Identifiable, Hashable, Sendable {
    /// "YYYY-MM-DD_UUID", stable across rescans.
    public var id: String
    public var kind: MediaKind
    public var mainPath: String
    public var overlayPath: String?
    public var date: Date
    public var dateSource: DateSource = .filename
    /// Another history entry had nearly the same time but a different place.
    public var approximate = false
    public var location: Coordinate?
    public var status: ReviewStatus = .unreviewed
    public var favorite = false
    public var albumIDs: Set<UUID> = []
    public var eventID: UUID?
    public var analysis: Analysis?
    public var facesScanned = false

    public init(id: String, kind: MediaKind, mainPath: String, overlayPath: String? = nil, date: Date) {
        self.id = id
        self.kind = kind
        self.mainPath = mainPath
        self.overlayPath = overlayPath
        self.date = date
    }

    public var url: URL { URL(fileURLWithPath: mainPath) }
    public var overlayURL: URL? { overlayPath.map { URL(fileURLWithPath: $0) } }
}

public struct Album: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var name: String
    public init(name: String) { self.name = name }
}

public struct Event: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var name: String
    public var start: Date
    /// Set once the user renames or builds it; automatic regrouping leaves it alone.
    public var userEdited = false
    public init(name: String, start: Date) {
        self.name = name
        self.start = start
    }
}

public struct MissingEntry: Codable, Hashable, Sendable {
    public var date: Date
    public var kind: MediaKind
}

public struct Catalog: Codable, Sendable {
    public var sourceRoot: String = ""
    public var items: [MediaItem] = []
    public var albums: [Album] = []
    public var events: [Event] = []
    public var missing: [MissingEntry] = []
    /// Seconds between file modification times and the history's UTC times.
    public var timeOffset: Int?
    public init() {}
}

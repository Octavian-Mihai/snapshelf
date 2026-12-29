import Foundation

public struct HistoryEntry: Sendable, Equatable {
    public var date: Date
    public var kind: MediaKind
    public var location: Coordinate?
    public init(date: Date, kind: MediaKind, location: Coordinate?) {
        self.date = date
        self.kind = kind
        self.location = location
    }
}

/// Reads Snapchat's `json/memories_history.json`.
public enum HistoryParser {
    private struct File: Decodable {
        struct Row: Decodable {
            let date: String
            let type: String
            let location: String?
            enum CodingKeys: String, CodingKey {
                case date = "Date", type = "Media Type", location = "Location"
            }
        }
        let rows: [Row]
        enum CodingKeys: String, CodingKey { case rows = "Saved Media" }
    }

    public static func parse(_ data: Data) throws -> [HistoryEntry] {
        let file = try JSONDecoder().decode(File.self, from: data)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss 'UTC'"
        return file.rows.compactMap { row in
            guard let date = formatter.date(from: row.date) else { return nil }
            let kind: MediaKind = row.type.lowercased() == "video" ? .video : .photo
            return HistoryEntry(date: date, kind: kind, location: coordinate(from: row.location))
        }
    }

    /// Parses "Latitude, Longitude: 48.85, 2.29". (0, 0) means unknown.
    public static func coordinate(from text: String?) -> Coordinate? {
        guard let tail = text?.split(separator: ":").last else { return nil }
        let parts = tail.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count == 2, parts[0] != 0 || parts[1] != 0 else { return nil }
        return Coordinate(latitude: parts[0], longitude: parts[1])
    }
}

import Foundation

public enum Duplicates {
    public struct Group: Identifiable, Sendable {
        public var id: String { itemIDs[0] }
        /// Best copy first.
        public var itemIDs: [String]
        public var exact: Bool
    }

    static let nearDistance: Float = 0.4

    /// Exact copies, then visually near-identical photos taken within ten minutes. Trashed items are ignored.
    public static func find(in items: [MediaItem]) -> [Group] {
        let live = items.filter { $0.status != .trashed && $0.analysis != nil }
        var groups: [Group] = []
        var grouped = Set<String>()
        for copies in Dictionary(grouping: live, by: { $0.analysis!.contentHash }).values where copies.count > 1 {
            let ordered = copies.sorted { preference($0) > preference($1) }
            groups.append(Group(itemIDs: ordered.map(\.id), exact: true))
            grouped.formUnion(ordered.dropFirst().map(\.id))
        }
        let photos = live.filter { $0.kind == .photo && !grouped.contains($0.id) && !$0.analysis!.featurePrint.isEmpty }
            .sorted { $0.date < $1.date }
        var used = Set<String>()
        for (i, first) in photos.enumerated() where !used.contains(first.id) {
            var cluster = [first]
            for other in photos.dropFirst(i + 1) {
                if other.date.timeIntervalSince(first.date) > 600 { break }
                if !used.contains(other.id),
                   distance(first.analysis!.featurePrint, other.analysis!.featurePrint) < nearDistance {
                    cluster.append(other)
                }
            }
            if cluster.count > 1 {
                used.formUnion(cluster.map(\.id))
                groups.append(Group(itemIDs: cluster.sorted { preference($0) > preference($1) }.map(\.id), exact: false))
            }
        }
        return groups.sorted { $0.id < $1.id }
    }

    /// Black frames and clips under a second.
    public static func junk(in items: [MediaItem]) -> [MediaItem] {
        items.filter { item in
            guard item.status == .unreviewed, let a = item.analysis else { return false }
            return a.brightness < 0.06 || (a.duration ?? 10) < 1.0
        }
    }

    private static func preference(_ item: MediaItem) -> Int {
        (item.favorite ? 16 : 0) + (item.status == .kept ? 8 : 0) + (item.albumIDs.isEmpty ? 0 : 4)
            + (item.location == nil ? 0 : 2) + (item.overlayPath == nil ? 0 : 1)
    }

    static func distance(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count else { return .infinity }
        return zip(a, b).reduce(0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }.squareRoot()
    }
}

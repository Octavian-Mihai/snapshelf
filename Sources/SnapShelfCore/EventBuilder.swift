import Foundation

/// Groups shots into events: bursts close in time and place, and trips away from home.
public enum EventBuilder {
    static let gap: TimeInterval = 6 * 3600
    static let radiusKm = 30.0
    static let burstSize = 8
    static let awayKm = 80.0
    static let tripGap: TimeInterval = 36 * 3600

    public static func rebuild(_ catalog: inout Catalog, cities: CityIndex) {
        let manual = catalog.events.filter(\.userEdited)
        let manualIDs = Set(manual.map(\.id))
        var events = manual
        for i in catalog.items.indices {
            if let id = catalog.items[i].eventID, !manualIDs.contains(id) { catalog.items[i].eventID = nil }
        }
        let free = catalog.items.indices
            .filter { catalog.items[$0].eventID == nil && catalog.items[$0].dateSource == .history }
            .sorted { catalog.items[$0].date < catalog.items[$1].date }

        var clusters: [[Int]] = []
        var last: Date?, anchor: Coordinate?
        for i in free {
            let item = catalog.items[i]
            let far = anchor.flatMap { a in item.location.map { $0.distance(to: a) > radiusKm } } ?? false
            if let l = last, item.date.timeIntervalSince(l) <= gap, !far {
                clusters[clusters.count - 1].append(i)
                anchor = anchor ?? item.location
            } else {
                clusters.append([i])
                anchor = item.location
            }
            last = item.date
        }

        let home = homeLocation(catalog.items)
        func isAway(_ cluster: [Int]) -> Bool {
            guard let home, let c = centre(cluster.compactMap { catalog.items[$0].location }) else { return false }
            return c.distance(to: home) > awayKm
        }
        var merged: [(items: [Int], away: Bool)] = []
        for cluster in clusters {
            let away = isAway(cluster)
            if away, let previous = merged.last, previous.away,
               catalog.items[cluster[0]].date.timeIntervalSince(catalog.items[previous.items.last!].date) <= tripGap {
                merged[merged.count - 1].items += cluster
            } else {
                merged.append((cluster, away))
            }
        }

        var names = Set(events.map(\.name))
        for group in merged where group.items.count >= burstSize || (group.away && group.items.count >= 3) {
            let start = catalog.items[group.items[0]].date
            let end = catalog.items[group.items.last!].date
            let location = centre(group.items.compactMap { catalog.items[$0].location })
            let zone = cities.timeZone(for: location)
            let city = location.flatMap { cities.nearest(to: $0) }?.name
            let name = unique(name(city: city, start: start, end: end, trip: group.away, zone: zone), in: &names)
            let event = Event(name: name, start: start)
            events.append(event)
            for i in group.items { catalog.items[i].eventID = event.id }
        }
        catalog.events = events.sorted { $0.start < $1.start }
    }

    static func name(city: String?, start: Date, end: Date, trip: Bool, zone: TimeZone) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = zone
        f.dateFormat = "MMM d"
        let first = f.string(from: start), lastDay = f.string(from: end)
        let span = first == lastDay ? first : "\(first) to \(lastDay)"
        let place = city ?? "Event"
        return trip ? "\(place) trip, \(span)" : "\(place), \(span)"
    }

    private static func unique(_ name: String, in taken: inout Set<String>) -> String {
        var candidate = name, n = 2
        while taken.contains(candidate) {
            candidate = "\(name) (\(n))"
            n += 1
        }
        taken.insert(candidate)
        return candidate
    }

    static func homeLocation(_ items: [MediaItem]) -> Coordinate? {
        var bins: [String: [Coordinate]] = [:]
        for location in items.compactMap(\.location) {
            bins["\(Int((location.latitude * 5).rounded())),\(Int((location.longitude * 5).rounded()))", default: []].append(location)
        }
        return bins.values.max { $0.count < $1.count }.flatMap(centre)
    }

    static func centre(_ points: [Coordinate]) -> Coordinate? {
        guard !points.isEmpty else { return nil }
        let n = Double(points.count)
        return Coordinate(latitude: points.map(\.latitude).reduce(0, +) / n,
                          longitude: points.map(\.longitude).reduce(0, +) / n)
    }
}

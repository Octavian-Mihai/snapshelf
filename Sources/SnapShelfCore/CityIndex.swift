import Foundation

public struct City: Sendable {
    public var name: String
    public var coordinate: Coordinate
    public var country: String
    public var timeZone: String
}

/// Offline nearest-city lookup (GeoNames cities15000, CC BY 4.0).
public struct CityIndex: Sendable {
    private var grid: [Int: [City]] = [:]

    public init(tsv: String) {
        for line in tsv.split(separator: "\n") {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard f.count >= 5, let lat = Double(f[1]), let lon = Double(f[2]) else { continue }
            let city = City(name: String(f[0]), coordinate: Coordinate(latitude: lat, longitude: lon),
                            country: String(f[3]), timeZone: String(f[4]))
            grid[Self.key(Int(lat.rounded(.down)), Int(lon.rounded(.down))), default: []].append(city)
        }
    }

    public static func load(from url: URL?) -> CityIndex {
        CityIndex(tsv: url.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "")
    }

    public func nearest(to c: Coordinate, within km: Double = 100) -> City? {
        let lat = Int(c.latitude.rounded(.down)), lon = Int(c.longitude.rounded(.down))
        var best: (City, Double)?
        for dLat in -1...1 {
            for dLon in -2...2 {
                for city in grid[Self.key(lat + dLat, lon + dLon)] ?? [] {
                    let d = city.coordinate.distance(to: c)
                    if d <= km && d < (best?.1 ?? .infinity) { best = (city, d) }
                }
            }
        }
        return best?.0
    }

    public func timeZone(for location: Coordinate?) -> TimeZone {
        location.flatMap { nearest(to: $0, within: 300) }
            .flatMap { TimeZone(identifier: $0.timeZone) } ?? .current
    }

    private static func key(_ lat: Int, _ lon: Int) -> Int { lat * 1000 + lon }
}

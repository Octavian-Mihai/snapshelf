import CoreGraphics
import XCTest
@testable import SnapShelfCore

final class CoreTests: XCTestCase {
    let base = Date(timeIntervalSince1970: 1_700_000_000)  // 2023-11-14 22:13:20 UTC

    func file(_ name: String, _ kind: MediaKind, _ date: Date, offset: Double) -> ScannedFile {
        let day = Matcher.day(date)
        return ScannedFile(id: "\(day)_\(name)", kind: kind, main: URL(fileURLWithPath: "/x/\(name)"),
                           modified: date.addingTimeInterval(offset), day: day)
    }

    func testParsesHistory() throws {
        let json = #"{"Saved Media":[{"Date":"2021-05-04 10:00:00 UTC","Media Type":"Image","Location":"Latitude, Longitude: 48.8584, 2.2945"},{"Date":"2020-01-01 00:00:00 UTC","Media Type":"Video","Location":"Latitude, Longitude: 0.0, 0.0"}]}"#
        let entries = try HistoryParser.parse(Data(json.utf8))
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[0].location?.latitude, 48.8584)
        XCTAssertEqual(entries[1].kind, .video)
        XCTAssertNil(entries[1].location)
    }

    func testParsesFileNames() {
        XCTAssertEqual(Scanner.parseName("2023-08-24_AB-CD-main.jpg")?.id, "2023-08-24_AB-CD")
        XCTAssertEqual(Scanner.parseName("2023-08-24_AB-CD-overlay.png")?.isOverlay, true)
        XCTAssertNil(Scanner.parseName("memories_history.html"))
        XCTAssertNil(Scanner.parseName("holiday.jpg"))
    }

    func testMatchesThroughAFixedOffset() {
        let history = (0..<6).map { i in
            HistoryEntry(date: base.addingTimeInterval(Double(i) * 500), kind: .photo,
                         location: Coordinate(latitude: 10 + Double(i), longitude: 20))
        }
        let files = history.enumerated().map { i, e in file("f\(i)", .photo, e.date, offset: 18000 + Double(i % 2)) }
        let result = Matcher.match(files: files, history: history.shuffled())
        XCTAssertEqual(result.offset, 18000)
        XCTAssertEqual(result.items.map(\.location?.latitude), [10, 11, 12, 13, 14, 15])
        XCTAssertTrue(result.missing.isEmpty)
    }

    func testReportsMissingAndMarksTies() {
        let a = HistoryEntry(date: base, kind: .video, location: Coordinate(latitude: 1, longitude: 1))
        let b = HistoryEntry(date: base.addingTimeInterval(1), kind: .video, location: Coordinate(latitude: 2, longitude: 2))
        let result = Matcher.match(files: [file("one", .video, a.date, offset: -3600)], history: [a, b])
        XCTAssertEqual(result.missing.count, 1)
        XCTAssertEqual(result.items[0].location?.latitude, 1)
        XCTAssertTrue(result.items[0].approximate)
    }

    func testFallsBackToFileNameWhenTimesAreLost() {
        let history = [HistoryEntry(date: base, kind: .photo, location: nil),
                       HistoryEntry(date: base.addingTimeInterval(86400), kind: .photo, location: nil),
                       HistoryEntry(date: base.addingTimeInterval(86460), kind: .photo, location: nil)]
        let files = history.enumerated().map { i, e in file("f\(i)", .photo, e.date, offset: 1e7 + Double(i) * 137) }
        let result = Matcher.match(files: files, history: history)
        XCTAssertNil(result.offset)
        // A day with a single shot can still be paired; a day with two can't.
        XCTAssertEqual(result.items.map(\.dateSource), [.history, .filename, .filename])
    }

    func testBuildsBurstsAndTrips() {
        var catalog = Catalog()
        func add(_ count: Int, at date: Date, _ lat: Double, _ lon: Double) {
            for i in 0..<count {
                var item = MediaItem(id: "\(date.timeIntervalSince1970)-\(i)", kind: .photo, mainPath: "/x",
                                     date: date.addingTimeInterval(Double(i) * 60))
                item.dateSource = .history
                item.location = Coordinate(latitude: lat, longitude: lon)
                catalog.items.append(item)
            }
        }
        for day in 0..<20 { add(1, at: base.addingTimeInterval(Double(day) * 86400), 40.7, -74.0) }  // home
        add(9, at: base.addingTimeInterval(30 * 86400), 40.7, -74.0)  // burst
        add(2, at: base.addingTimeInterval(40 * 86400), 41.89, 12.48)  // trip, day 1
        add(2, at: base.addingTimeInterval(41 * 86400), 41.90, 12.49)  // trip, day 2
        let cities = CityIndex(tsv: "New York\t40.71\t-74.0\tUS\tAmerica/New_York\nRome\t41.89\t12.48\tIT\tEurope/Rome")
        EventBuilder.rebuild(&catalog, cities: cities)
        XCTAssertEqual(catalog.events.count, 2)
        XCTAssertTrue(catalog.events[0].name.hasPrefix("New York, "))
        XCTAssertTrue(catalog.events[1].name.hasPrefix("Rome trip, "))
        XCTAssertEqual(catalog.items.filter { $0.eventID == catalog.events[1].id }.count, 4)
    }

    func testExportNaming() {
        let zone = TimeZone(identifier: "America/New_York")!
        let item = MediaItem(id: "a", kind: .photo, mainPath: "/x", date: base)
        XCTAssertEqual(Exporter.folder(for: item, event: nil, zone: zone), "2023/11")
        XCTAssertEqual(Exporter.folder(for: item, event: "Night/Out: x", zone: zone), "2023/Night-Out- x")
        XCTAssertEqual(Exporter.stem(for: base, zone: zone), "2023-11-14_17-13-20")
    }

    func testFindsExactAndNearDuplicates() {
        func item(_ id: String, _ hash: String, _ print: [Float]) -> MediaItem {
            var item = MediaItem(id: id, kind: .photo, mainPath: "/x", date: base)
            item.analysis = Analysis(contentHash: hash, featurePrint: print, labels: [], brightness: 0.5, duration: nil)
            return item
        }
        let groups = Duplicates.find(in: [item("a", "1", [1, 0]), item("b", "1", [1, 0]),
                                          item("c", "2", [0, 1]), item("d", "3", [0.1, 0.99])])
        XCTAssertEqual(groups.map(\.exact), [true, false])
        XCTAssertEqual(groups[1].itemIDs.sorted(), ["c", "d"])
    }

    func testAlignmentTransform() {
        let from = [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 0, y: 1)]
        let expected = CGAffineTransform(translationX: 5, y: 7).rotated(by: .pi / 3).scaledBy(x: 2, y: 2)
        let result = FaceEngine.similarityTransform(from: from, to: from.map { $0.applying(expected) })
        for point in from {
            XCTAssertEqual(point.applying(result).x, point.applying(expected).x, accuracy: 1e-6)
            XCTAssertEqual(point.applying(result).y, point.applying(expected).y, accuracy: 1e-6)
        }
    }
}

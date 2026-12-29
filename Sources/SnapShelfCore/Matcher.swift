import Foundation

/// Pairs files with history entries. The history has no file IDs, but each file's
/// modification time is the capture time shifted by a fixed offset.
public enum Matcher {
    public struct Output: Sendable {
        public var items: [MediaItem]
        public var missing: [MissingEntry]
        /// nil when modification times were unusable.
        public var offset: Int?
    }

    static let tolerance = 3.0

    public static func match(files: [ScannedFile], history: [HistoryEntry]) -> Output {
        let offsets = detectOffsets(files: files, history: history)
        var sorted: [MediaKind: [(index: Int, time: Double)]] = [:]
        for (i, entry) in history.enumerated() {
            sorted[entry.kind, default: []].append((i, entry.date.timeIntervalSince1970))
        }
        for key in sorted.keys { sorted[key]!.sort { $0.time < $1.time } }

        // Closest pairs first, one history entry per file.
        var candidates: [(diff: Double, file: Int, entry: Int)] = []
        for (f, file) in files.enumerated() {
            for offset in offsets {
                let target = file.modified.timeIntervalSince1970 - Double(offset)
                for (entry, time) in neighbours(of: target, in: sorted[file.kind] ?? [])
                where day(history[entry].date) == file.day {
                    candidates.append((abs(time - target), f, entry))
                }
            }
        }
        candidates.sort { ($0.diff, $0.file, $0.entry) < ($1.diff, $1.file, $1.entry) }
        var assigned: [Int: Int] = [:]
        var used = Set<Int>()
        for c in candidates where assigned[c.file] == nil && !used.contains(c.entry) {
            assigned[c.file] = c.entry
            used.insert(c.entry)
        }

        // Leftovers: if a day has exactly one unused entry and one unmatched file, pair them.
        var freeFiles: [String: [Int]] = [:], freeEntries: [String: [Int]] = [:]
        for f in files.indices where assigned[f] == nil { freeFiles["\(files[f].kind)\(files[f].day)", default: []].append(f) }
        for e in history.indices where !used.contains(e) { freeEntries["\(history[e].kind)\(day(history[e].date))", default: []].append(e) }
        for (key, list) in freeFiles where list.count == 1 && freeEntries[key]?.count == 1 {
            assigned[list[0]] = freeEntries[key]![0]
            used.insert(freeEntries[key]![0])
        }

        var ambiguous = Set<Int>()
        for (f, e) in assigned {
            let time = history[e].date.timeIntervalSince1970
            for (other, _) in neighbours(of: time, in: sorted[files[f].kind] ?? []) where other != e {
                if differentPlace(history[e].location, history[other].location) { ambiguous.insert(f) }
            }
        }

        let items = files.enumerated().map { f, file -> MediaItem in
            var item = MediaItem(id: file.id, kind: file.kind, mainPath: file.main.path,
                                 overlayPath: file.overlay?.path, date: noon(of: file.day) ?? file.modified)
            if let e = assigned[f] {
                item.date = history[e].date
                item.dateSource = .history
                item.location = history[e].location
                item.approximate = ambiguous.contains(f)
            }
            return item
        }
        let missing = history.enumerated()
            .filter { !used.contains($0.offset) }
            .map { MissingEntry(date: $0.element.date, kind: $0.element.kind) }
            .sorted { $0.date < $1.date }
        return Output(items: items, missing: missing, offset: offsets.first)
    }

    /// Tries every 15-minute offset and keeps the best, plus a daylight-saving neighbour if it helps.
    static func detectOffsets(files: [ScannedFile], history: [HistoryEntry]) -> [Int] {
        var times: [MediaKind: Set<Int>] = [:]
        for entry in history { times[entry.kind, default: []].insert(Int(entry.date.timeIntervalSince1970)) }
        let sample = files.count > 400
            ? stride(from: 0, to: files.count, by: files.count / 400).map { files[$0] }
            : files
        func hits(_ offset: Int) -> Set<String> {
            var found = Set<String>()
            for file in sample {
                let target = Int(file.modified.timeIntervalSince1970.rounded()) - offset
                if let set = times[file.kind], (-2...2).contains(where: { set.contains(target + $0) }) {
                    found.insert(file.id)
                }
            }
            return found
        }
        var best = 0, bestHits = Set<String>()
        for offset in stride(from: -14 * 3600, through: 14 * 3600, by: 900) {
            let found = hits(offset)
            if found.count > bestHits.count { (best, bestHits) = (offset, found) }
        }
        // Chance matches are rare; require a clear signal.
        guard !sample.isEmpty, bestHits.count * 2 >= sample.count else { return [] }
        let threshold = max(2, sample.count / 20)
        let extra = [best - 3600, best + 3600].filter { hits($0).subtracting(bestHits).count >= threshold }
        return [best] + extra
    }

    private static func neighbours(of time: Double, in list: [(index: Int, time: Double)]) -> [(Int, Double)] {
        var low = 0, high = list.count
        while low < high {
            let mid = (low + high) / 2
            if list[mid].time < time - tolerance { low = mid + 1 } else { high = mid }
        }
        var result: [(Int, Double)] = []
        while low < list.count && list[low].time <= time + tolerance {
            result.append((list[low].index, list[low].time))
            low += 1
        }
        return result
    }

    private static func differentPlace(_ a: Coordinate?, _ b: Coordinate?) -> Bool {
        guard let a, let b else { return (a == nil) != (b == nil) }
        return a.distance(to: b) > 0.5
    }

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    static func day(_ date: Date) -> String { dayFormatter.string(from: date) }
    static func noon(of day: String) -> Date? { dayFormatter.date(from: day)?.addingTimeInterval(12 * 3600) }
}

import AppKit
import SnapShelfCore
import SwiftUI

enum SidebarItem: Hashable {
    case all, unreviewed, kept, trash, favorites
    case album(UUID), event(UUID)
    case cull, duplicates, map, people, person(UUID), missing, export
}

enum AppResources {
    static func url(_ name: String) -> URL? {
        var folders: [URL] = []
        if let path = ProcessInfo.processInfo.environment["SNAPSHELF_RESOURCES"] {
            folders.append(URL(fileURLWithPath: path))
        }
        if let bundled = Bundle.main.resourceURL { folders.append(bundled) }
        folders.append(URL(fileURLWithPath: "Resources"))
        return folders.map { $0.appendingPathComponent(name) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }
}

struct Progress: Equatable {
    var title: String
    var done: Int
    var total: Int
}

@MainActor
final class AppModel: ObservableObject {
    @Published var catalog = Catalog() { didSet { scheduleSave() } }
    @Published var faces = FaceLibrary() { didSet { scheduleSave() } }
    @Published var sidebar: SidebarItem? = .all
    @Published var selection = Set<String>()
    @Published var search = ""
    @Published var yearFilter: Int?
    @Published var monthFilter: Int?
    @Published var kindFilter: MediaKind?
    @Published var viewerStart: String?
    @Published var analysisProgress: Progress?
    @Published var faceProgress: Progress?
    @Published var errorMessage: String?
    @Published private(set) var canUndo = false

    let store = CatalogStore()
    lazy var cities = CityIndex.load(from: AppResources.url("cities.tsv"))

    private var undoStack: [[MediaItem]] = [] { didSet { canUndo = !undoStack.isEmpty } }
    private var saveTask: Task<Void, Never>?
    private var analysisTask: Task<Void, Never>?
    private var faceTask: Task<Void, Never>?
    private var loading = true

    init() {
        do {
            catalog = try store.load(Catalog.self, from: "catalog.json") ?? Catalog()
            faces = try store.load(FaceLibrary.self, from: "faces.json") ?? FaceLibrary()
        } catch {
            errorMessage = "The saved catalog couldn't be read: \(error.localizedDescription)"
        }
        loading = false
        // `SnapShelf --import <folder>` imports without the open panel.
        let arguments = CommandLine.arguments
        if let flag = arguments.firstIndex(of: "--import"), arguments.indices.contains(flag + 1) {
            importExport(URL(fileURLWithPath: arguments[flag + 1]))
        } else if !catalog.items.isEmpty {
            startAnalysis()
        }
    }

    // MARK: Saving

    private func scheduleSave() {
        guard !loading else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    func saveNow() {
        guard !loading else { return }
        do {
            try store.save(catalog, to: "catalog.json")
            try store.save(faces, to: "faces.json")
        } catch {
            errorMessage = "Saving failed: \(error.localizedDescription)"
        }
    }

    // MARK: Import

    func chooseExport() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.message = "Choose the folder that holds your unzipped Snapchat export (all the memories folders)."
        panel.prompt = "Import"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        importExport(url)
    }

    func importExport(_ url: URL) {
        analysisTask?.cancel()
        faceTask?.cancel()
        analysisProgress = Progress(title: "Reading export", done: 0, total: 0)
        let old = catalog
        let cities = self.cities
        Task {
            do {
                let imported = try await Task.detached(priority: .userInitiated) {
                    var catalog = try Library.importExport(at: url, merging: old)
                    EventBuilder.rebuild(&catalog, cities: cities)
                    return catalog
                }.value
                catalog = imported
                undoStack = []
                saveNow()
                startAnalysis()
            } catch {
                analysisProgress = nil
                errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: Background analysis

    func startAnalysis() {
        analysisTask?.cancel()
        let pending = catalog.items.filter { $0.analysis == nil }
        guard !pending.isEmpty else { analysisProgress = nil; return }
        analysisProgress = Progress(title: "Analysing", done: 0, total: pending.count)
        analysisTask = Task { [weak self] in
            var results: [String: Analysis] = [:]
            var done = 0
            await withTaskGroup(of: (String, Analysis?).self) { group in
                var next = 0
                func add() {
                    guard next < pending.count, !Task.isCancelled else { return }
                    let item = pending[next]
                    next += 1
                    group.addTask(priority: .utility) { (item.id, await Analyzer.analyze(item)) }
                }
                for _ in 0..<4 { add() }
                while let (id, analysis) = await group.next() {
                    if let analysis { results[id] = analysis }
                    done += 1
                    if Task.isCancelled { break }
                    self?.analysisProgress?.done = done
                    // Publish in batches so the grid isn't redrawn for every item.
                    if results.count >= 50 {
                        self?.apply(results)
                        results = [:]
                    }
                    add()
                }
            }
            self?.apply(results)
            if !Task.isCancelled { self?.analysisProgress = nil }
        }
    }

    private func apply(_ results: [String: Analysis]) {
        var updated = catalog
        for i in updated.items.indices {
            if let analysis = results[updated.items[i].id] { updated.items[i].analysis = analysis }
        }
        catalog = updated
    }

    // MARK: Faces

    func scanFaces() {
        guard faceTask == nil || faceProgress == nil else { return }
        guard let package = AppResources.url("SFace.mlpackage") else {
            errorMessage = "The face model (SFace.mlpackage) is missing from the app."
            return
        }
        let pending = catalog.items.filter { !$0.facesScanned && $0.status != .trashed }
        faceProgress = Progress(title: "Finding faces", done: 0, total: pending.count)
        let cache = store.directory.appendingPathComponent("Models")
        faceTask = Task { [weak self] in
            do {
                let engine = try await Task.detached { try FaceEngine(package: package, cache: cache) }.value
                var found: [FaceRecord] = [], scanned = Set<String>()
                for (index, item) in pending.enumerated() {
                    if Task.isCancelled { break }
                    let records = await Task.detached(priority: .utility) { await engine.faces(in: item) }.value
                    found += records
                    scanned.insert(item.id)
                    self?.faceProgress?.done = index + 1
                    if scanned.count >= 100 {
                        self?.apply(faces: found, scanned: scanned)
                        found = []
                        scanned = []
                    }
                }
                self?.apply(faces: found, scanned: scanned)
            } catch {
                self?.errorMessage = "Face recognition couldn't start: \(error.localizedDescription)"
            }
            self?.faceProgress = nil
        }
    }

    func stopFaces() { faceTask?.cancel() }

    private func apply(faces found: [FaceRecord], scanned: Set<String>) {
        var library = faces
        library.faces.removeAll { scanned.contains($0.itemID) && !$0.pinned }
        library.faces += found
        FaceClustering.cluster(&library)
        faces = library
        var updated = catalog
        for i in updated.items.indices where scanned.contains(updated.items[i].id) {
            updated.items[i].facesScanned = true
        }
        catalog = updated
    }

    func rename(person id: UUID, to name: String) {
        if let i = faces.people.firstIndex(where: { $0.id == id }) { faces.people[i].name = name }
    }

    func hide(person id: UUID) {
        if let i = faces.people.firstIndex(where: { $0.id == id }) { faces.people[i].hidden = true }
        if sidebar == .person(id) { sidebar = .people }
    }

    func merge(person from: UUID, into: UUID) {
        FaceClustering.move(&faces, from: from, to: into)
        sidebar = .person(into)
    }

    /// "This isn't them": detaches the selected items' faces from a person.
    func remove(itemIDs: Set<String>, from person: UUID) {
        var library = faces
        for i in library.faces.indices where library.faces[i].personID == person && itemIDs.contains(library.faces[i].itemID) {
            library.faces[i].personID = nil
            library.faces[i].pinned = true
        }
        faces = library
        selection = []
    }

    // MARK: Editing

    private func edit(_ ids: Set<String>, _ change: (inout MediaItem) -> Void) {
        var before: [MediaItem] = []
        var updated = catalog
        for i in updated.items.indices where ids.contains(updated.items[i].id) {
            before.append(updated.items[i])
            change(&updated.items[i])
        }
        guard !before.isEmpty else { return }
        undoStack.append(before)
        if undoStack.count > 200 { undoStack.removeFirst() }
        catalog = updated
    }

    func undo() {
        guard let before = undoStack.popLast() else { return }
        let old = Dictionary(uniqueKeysWithValues: before.map { ($0.id, $0) })
        var updated = catalog
        for i in updated.items.indices {
            guard let previous = old[updated.items[i].id] else { continue }
            updated.items[i].status = previous.status
            updated.items[i].favorite = previous.favorite
            updated.items[i].albumIDs = previous.albumIDs
            updated.items[i].eventID = previous.eventID
        }
        catalog = updated
    }

    func setStatus(_ status: ReviewStatus, for ids: Set<String>) {
        edit(ids) { $0.status = status }
    }

    func toggleFavorite(_ ids: Set<String>) {
        let value = !catalog.items.filter { ids.contains($0.id) }.allSatisfy(\.favorite)
        edit(ids) { $0.favorite = value }
    }

    func toggle(album: UUID, for ids: Set<String>) {
        let all = catalog.items.filter { ids.contains($0.id) }.allSatisfy { $0.albumIDs.contains(album) }
        edit(ids) { item in
            if all { item.albumIDs.remove(album) } else { item.albumIDs.insert(album) }
        }
    }

    @discardableResult
    func newAlbum(named name: String = "New Album") -> UUID {
        var unique = name, n = 2
        while catalog.albums.contains(where: { $0.name == unique }) {
            unique = "\(name) \(n)"
            n += 1
        }
        let album = Album(name: unique)
        catalog.albums.append(album)
        return album.id
    }

    func rename(album id: UUID, to name: String) {
        if let i = catalog.albums.firstIndex(where: { $0.id == id }) { catalog.albums[i].name = name }
    }

    func delete(album id: UUID) {
        var updated = catalog
        updated.albums.removeAll { $0.id == id }
        for i in updated.items.indices { updated.items[i].albumIDs.remove(id) }
        catalog = updated
        if sidebar == .album(id) { sidebar = .all }
    }

    func rename(event id: UUID, to name: String) {
        if let i = catalog.events.firstIndex(where: { $0.id == id }) {
            catalog.events[i].name = name
            catalog.events[i].userEdited = true
        }
    }

    func newEvent(from ids: Set<String>) {
        guard let first = catalog.items.first(where: { ids.contains($0.id) }) else { return }
        var event = Event(name: "New event", start: first.date)
        event.userEdited = true
        catalog.events.append(event)
        catalog.events.sort { $0.start < $1.start }
        move(ids, toEvent: event.id)
        sidebar = .event(event.id)
    }

    func move(_ ids: Set<String>, toEvent id: UUID?) {
        if let id, let i = catalog.events.firstIndex(where: { $0.id == id }) { catalog.events[i].userEdited = true }
        edit(ids) { $0.eventID = id }
        dropEmptyEvents()
    }

    func merge(event from: UUID, into: UUID) {
        move(Set(catalog.items.filter { $0.eventID == from }.map(\.id)), toEvent: into)
        sidebar = .event(into)
    }

    func dissolve(event id: UUID) {
        move(Set(catalog.items.filter { $0.eventID == id }.map(\.id)), toEvent: nil)
        if sidebar == .event(id) { sidebar = .all }
    }

    private func dropEmptyEvents() {
        let used = Set(catalog.items.compactMap(\.eventID))
        // Keep events that undo could still bring back.
        let undoable = Set(undoStack.flatMap { $0.compactMap(\.eventID) })
        catalog.events.removeAll { !used.contains($0.id) && !undoable.contains($0.id) }
    }

    // MARK: Queries

    func item(_ id: String) -> MediaItem? { catalog.items.first { $0.id == id } }

    func count(_ place: SidebarItem) -> Int { base(for: place).count }

    private func base(for place: SidebarItem) -> [MediaItem] {
        let items = catalog.items
        switch place {
        case .all: return items.filter { $0.status != .trashed }
        case .unreviewed: return items.filter { $0.status == .unreviewed }
        case .kept: return items.filter { $0.status == .kept }
        case .trash: return items.filter { $0.status == .trashed }
        case .favorites: return items.filter { $0.favorite && $0.status != .trashed }
        case .album(let id): return items.filter { $0.albumIDs.contains(id) && $0.status != .trashed }
        case .event(let id): return items.filter { $0.eventID == id && $0.status != .trashed }
        case .person(let id):
            let ids = Set(faces.faces.filter { $0.personID == id }.map(\.itemID))
            return items.filter { ids.contains($0.id) && $0.status != .trashed }
        default: return []
        }
    }

    var years: [Int] {
        Set(catalog.items.map { Calendar.current.component(.year, from: $0.date) }).sorted()
    }

    /// The items shown in the grid for the current sidebar choice and filters.
    var visibleItems: [MediaItem] {
        var items = base(for: sidebar ?? .all)
        let calendar = Calendar.current
        if let yearFilter { items = items.filter { calendar.component(.year, from: $0.date) == yearFilter } }
        if let monthFilter { items = items.filter { calendar.component(.month, from: $0.date) == monthFilter } }
        if let kindFilter { items = items.filter { $0.kind == kindFilter } }
        let words = search.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return items }
        var extra: [String: [String]] = [:]
        let names = Dictionary(faces.people.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        for face in faces.faces {
            if let id = face.personID, let name = names[id], !name.isEmpty { extra[face.itemID, default: []].append(name) }
        }
        let events = Dictionary(catalog.events.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let albums = Dictionary(catalog.albums.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        return items.filter { item in
            var text = item.analysis?.labels ?? []
            text += extra[item.id] ?? []
            if let e = item.eventID, let name = events[e] { text.append(name) }
            text += item.albumIDs.compactMap { albums[$0] }
            let haystack = text.joined(separator: " ").lowercased().replacingOccurrences(of: "_", with: " ")
            return words.allSatisfy(haystack.contains)
        }
    }

    /// Seconds into a video where a person first appears.
    func appearance(of person: UUID, in itemID: String) -> Double? {
        faces.faces.filter { $0.personID == person && $0.itemID == itemID }.map(\.time).min()
    }
}

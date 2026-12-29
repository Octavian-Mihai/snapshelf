import SnapShelfCore
import SwiftUI

struct ContentView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        Group {
            if model.catalog.items.isEmpty {
                WelcomeView()
            } else {
                NavigationSplitView {
                    SidebarView()
                        .navigationSplitViewColumnWidth(min: 200, ideal: 230)
                } detail: {
                    detail
                }
            }
        }
        .sheet(isPresented: Binding(get: { model.viewerStart != nil }, set: { if !$0 { model.viewerStart = nil } })) {
            if let start = model.viewerStart {
                ReviewView(ids: model.visibleItems.map(\.id), start: start, asSheet: true)
                    .environmentObject(model)
                    .frame(minWidth: 800, idealWidth: 1000, minHeight: 600, idealHeight: 750)
            }
        }
        .alert("SnapShelf", isPresented: Binding(get: { model.errorMessage != nil },
                                                  set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    @ViewBuilder private var detail: some View {
        switch model.sidebar ?? .all {
        case .cull: CullView()
        case .duplicates: DuplicatesView()
        case .map: PlacesView()
        case .people: PeopleView()
        case .missing: MissingView()
        case .export: ExportView()
        default: GridView()
        }
    }
}

private struct WelcomeView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 16) {
            Text("SnapShelf")
                .font(.system(size: 56, weight: .black).italic())
                .foregroundStyle(Theme.sunset)
            Text("Sort your Snapchat Memories. Everything stays on this Mac, and your export is never changed.")
                .foregroundStyle(.secondary)
            if let progress = model.analysisProgress {
                ProgressView(progress.title)
            } else {
                Button("Choose Export Folder…") { model.chooseExport() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            }
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct SidebarView: View {
    @EnvironmentObject private var model: AppModel
    @State private var renaming: SidebarItem?
    @State private var newName = ""

    var body: some View {
        List(selection: $model.sidebar) {
            Section("Library") {
                row("All", "square.grid.2x2", .all)
                row("To review", "circle.dashed", .unreviewed)
                row("Kept", "checkmark.circle", .kept)
                row("Favorites", "heart", .favorites)
                row("Trash", "trash", .trash)
            }
            Section("Tools") {
                Label("Cull", systemImage: "keyboard").tag(SidebarItem.cull)
                Label("Duplicates & junk", systemImage: "square.on.square").tag(SidebarItem.duplicates)
                Label("Map", systemImage: "map").tag(SidebarItem.map)
                Label("People", systemImage: "person.2").tag(SidebarItem.people)
                if !model.catalog.missing.isEmpty {
                    Label("Missing files", systemImage: "questionmark.folder")
                        .badge(model.catalog.missing.count)
                        .tag(SidebarItem.missing)
                }
                Label("Export", systemImage: "square.and.arrow.up").tag(SidebarItem.export)
            }
            Section("Albums") {
                ForEach(model.catalog.albums) { album in
                    row(album.name, "rectangle.stack", .album(album.id))
                        .contextMenu {
                            Button("Rename…") { startRenaming(.album(album.id), album.name) }
                            Button("Delete album", role: .destructive) { model.delete(album: album.id) }
                        }
                }
                Button {
                    let id = model.newAlbum()
                    startRenaming(.album(id), model.catalog.albums.last?.name ?? "")
                } label: {
                    Label("New album", systemImage: "plus")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            Section("Events") {
                ForEach(model.catalog.events) { event in
                    row(event.name, "calendar", .event(event.id))
                        .help("\(event.name), \(event.start.formatted(date: .abbreviated, time: .omitted))")
                        .contextMenu {
                            Button("Rename…") { startRenaming(.event(event.id), event.name) }
                            Menu("Merge into") {
                                ForEach(model.catalog.events.filter { $0.id != event.id }) { other in
                                    Button("\(other.name) \(other.start.formatted(.dateTime.year()))") {
                                        model.merge(event: event.id, into: other.id)
                                    }
                                }
                            }
                            Button("Ungroup", role: .destructive) { model.dissolve(event: event.id) }
                        }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let progress = model.analysisProgress, progress.total > 0 {
                VStack(alignment: .leading, spacing: 2) {
                    ProgressView(value: Double(progress.done), total: Double(progress.total))
                    Text("\(progress.title) \(progress.done) of \(progress.total)")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .padding(10)
            }
        }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Save") {
                let name = newName.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty {
                    if case .album(let id) = renaming { model.rename(album: id, to: name) }
                    if case .event(let id) = renaming { model.rename(event: id, to: name) }
                }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
    }

    private func startRenaming(_ item: SidebarItem, _ name: String) {
        newName = name
        renaming = item
    }

    private func row(_ title: String, _ icon: String, _ item: SidebarItem) -> some View {
        Label(title, systemImage: icon).badge(model.count(item)).tag(item)
    }
}

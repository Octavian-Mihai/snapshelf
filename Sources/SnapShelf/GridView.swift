import SnapShelfCore
import SwiftUI

struct GridView: View {
    @EnvironmentObject private var model: AppModel
    @State private var anchor: String?

    var body: some View {
        let items = model.visibleItems
        VStack(spacing: 0) {
            if case .person(let id) = model.sidebar { PersonHeader(personID: id) }
            ScrollView {
                if items.isEmpty {
                    Text("Nothing here").foregroundStyle(.secondary).padding(60)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130, maximum: 190), spacing: 8)], spacing: 8) {
                    ForEach(items) { item in
                        cell(item, in: items)
                    }
                }
                .padding(12)
            }
        }
        .navigationTitle(title)
        .navigationSubtitle(model.selection.isEmpty ? "\(items.count) items" : "\(model.selection.count) of \(items.count) selected")
        .searchable(text: $model.search, prompt: "dog, beach, a name…")
        .toolbar { toolbar(items) }
        .onChange(of: model.sidebar) { _ in model.selection = [] }
    }

    private var title: String {
        switch model.sidebar ?? .all {
        case .all: return "All memories"
        case .unreviewed: return "To review"
        case .kept: return "Kept"
        case .trash: return "Trash"
        case .favorites: return "Favorites"
        case .album(let id): return model.catalog.albums.first { $0.id == id }?.name ?? "Album"
        case .event(let id): return model.catalog.events.first { $0.id == id }?.name ?? "Event"
        case .person(let id):
            let name = model.faces.people.first { $0.id == id }?.name ?? ""
            return name.isEmpty ? "Unnamed person" : name
        default: return "SnapShelf"
        }
    }

    private func cell(_ item: MediaItem, in items: [MediaItem]) -> some View {
        ThumbnailView(item: item)
            .overlay(alignment: .bottomLeading) { badges(item) }
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(model.selection.contains(item.id) ? Theme.coral : .clear, lineWidth: 3)
            }
            .help(item.date.formatted(date: .abbreviated, time: .shortened))
            .gesture(TapGesture(count: 2).onEnded { model.viewerStart = item.id })
            .simultaneousGesture(TapGesture().onEnded { click(item, in: items) })
            .contextMenu {
                ItemMenu(ids: model.selection.contains(item.id) ? model.selection : [item.id])
            }
    }

    private func badges(_ item: MediaItem) -> some View {
        HStack(spacing: 3) {
            if item.kind == .video {
                Image(systemName: "play.fill")
                if let seconds = item.analysis?.duration { Text("\(Int(seconds.rounded()))s") }
            }
            if item.favorite { Image(systemName: "heart.fill") }
            if item.status == .kept { Image(systemName: "checkmark.circle.fill") }
            if item.status == .trashed { Image(systemName: "trash.fill") }
        }
        .font(.caption2.bold())
        .foregroundStyle(.white)
        .shadow(color: .black, radius: 2)
        .padding(5)
    }

    private func click(_ item: MediaItem, in items: [MediaItem]) {
        let flags = NSEvent.modifierFlags
        if flags.contains(.shift), let anchor,
           let a = items.firstIndex(where: { $0.id == anchor }),
           let b = items.firstIndex(where: { $0.id == item.id }) {
            model.selection.formUnion(items[min(a, b)...max(a, b)].map(\.id))
        } else if flags.contains(.command) {
            model.selection.formSymmetricDifference([item.id])
            anchor = item.id
        } else {
            model.selection = [item.id]
            anchor = item.id
        }
    }

    @ToolbarContentBuilder
    private func toolbar(_ items: [MediaItem]) -> some ToolbarContent {
        ToolbarItemGroup {
            Picker("Year", selection: $model.yearFilter) {
                Text("All years").tag(Int?.none)
                ForEach(model.years, id: \.self) { Text(String($0)).tag(Int?.some($0)) }
            }
            Picker("Month", selection: $model.monthFilter) {
                Text("All months").tag(Int?.none)
                ForEach(1...12, id: \.self) { Text(Calendar.current.monthSymbols[$0 - 1]).tag(Int?.some($0)) }
            }
            Picker("Type", selection: $model.kindFilter) {
                Text("All types").tag(MediaKind?.none)
                Text("Photos").tag(MediaKind?.some(.photo))
                Text("Videos").tag(MediaKind?.some(.video))
            }
            Menu {
                ItemMenu(ids: model.selection)
                Divider()
                Button("Select all") { model.selection = Set(items.map(\.id)) }
            } label: {
                Label("Actions", systemImage: "ellipsis.circle")
            }
        }
    }
}

struct ItemMenu: View {
    @EnvironmentObject private var model: AppModel
    let ids: Set<String>

    var body: some View {
        Group {
            Button("Keep") { model.setStatus(.kept, for: ids) }
            Button("Move to Trash") { model.setStatus(.trashed, for: ids) }
            Button("Back to review") { model.setStatus(.unreviewed, for: ids) }
            Button("Favorite") { model.toggleFavorite(ids) }
            Menu("Albums") {
                ForEach(model.catalog.albums) { album in
                    Button(album.name) { model.toggle(album: album.id, for: ids) }
                }
                Divider()
                Button("New album") { model.toggle(album: model.newAlbum(), for: ids) }
            }
            Menu("Event") {
                Button("New event from these") { model.newEvent(from: ids) }
                Button("Remove from event") { model.move(ids, toEvent: nil) }
                Divider()
                ForEach(model.catalog.events) { event in
                    Button("\(event.name) \(event.start.formatted(.dateTime.year()))") {
                        model.move(ids, toEvent: event.id)
                    }
                }
            }
            if case .person(let person) = model.sidebar {
                Button("Not this person") { model.remove(itemIDs: ids, from: person) }
            }
        }
        .disabled(ids.isEmpty)
    }
}

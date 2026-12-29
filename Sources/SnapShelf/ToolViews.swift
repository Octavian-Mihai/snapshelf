import MapKit
import SnapShelfCore
import SwiftUI

struct DuplicatesView: View {
    @EnvironmentObject private var model: AppModel
    @State private var groups: [Duplicates.Group] = []

    var body: some View {
        let junk = Duplicates.junk(in: model.catalog.items)
        let exact = groups.filter(\.exact)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                if let progress = model.analysisProgress {
                    Label("Still analysing (\(progress.done) of \(progress.total)). More may appear.", systemImage: "hourglass")
                        .foregroundStyle(.secondary)
                }
                if groups.isEmpty && junk.isEmpty {
                    Text("No duplicates or junk found.").foregroundStyle(.secondary)
                }
                if !exact.isEmpty {
                    Button("Trash the extra copy in all \(exact.count) identical groups") {
                        model.setStatus(.trashed, for: Set(exact.flatMap { $0.itemIDs.dropFirst() }))
                        refresh()
                    }
                    .buttonStyle(.borderedProminent)
                }
                ForEach(groups) { group in
                    VStack(alignment: .leading) {
                        HStack {
                            Text(group.exact ? "Identical" : "Very similar").font(.headline)
                            Spacer()
                            Button("Keep first, trash the rest") {
                                model.setStatus(.trashed, for: Set(group.itemIDs.dropFirst()))
                                refresh()
                            }
                        }
                        strip(group.itemIDs.compactMap { model.item($0) })
                    }
                }
                if !junk.isEmpty {
                    HStack {
                        Text("Black frames and clips under a second (\(junk.count))").font(.headline)
                        Spacer()
                        Button("Trash all") { model.setStatus(.trashed, for: Set(junk.map(\.id))) }
                    }
                    strip(junk)
                }
            }
            .padding()
        }
        .navigationTitle("Duplicates & junk")
        .onAppear { refresh() }
        .onChange(of: model.analysisProgress == nil) { _ in refresh() }
    }

    private func refresh() {
        let items = model.catalog.items
        Task {
            groups = await Task.detached { Duplicates.find(in: items) }.value
        }
    }

    private func strip(_ items: [MediaItem]) -> some View {
        ScrollView(.horizontal) {
            LazyHStack {
                ForEach(items) { item in
                    VStack {
                        ThumbnailView(item: item)
                            .frame(width: 120, height: 160)
                            .opacity(item.status == .trashed ? 0.35 : 1)
                            .onTapGesture {
                                model.setStatus(item.status == .trashed ? .unreviewed : .trashed, for: [item.id])
                            }
                            .help("Click to trash or restore")
                        Text(item.date.formatted(date: .abbreviated, time: .shortened)).font(.caption2)
                    }
                }
            }
        }
    }
}

struct PlacesView: View {
    @EnvironmentObject private var model: AppModel
    @State private var picked: [String] = []

    var body: some View {
        VStack(spacing: 0) {
            ClusterMap(items: model.catalog.items.filter { $0.status != .trashed && $0.location != nil }) { picked = $0 }
            if !picked.isEmpty {
                ScrollView(.horizontal) {
                    LazyHStack {
                        ForEach(picked.compactMap { model.item($0) }) { item in
                            ThumbnailView(item: item)
                                .frame(width: 105, height: 140)
                                .onTapGesture { model.viewerStart = item.id }
                                .contextMenu { ItemMenu(ids: [item.id]) }
                        }
                    }
                    .padding(8)
                }
                .frame(height: 165)
                HStack {
                    Text("\(picked.count) here")
                    Button("New event from these") { model.newEvent(from: Set(picked)) }
                }
                .padding(.bottom, 8)
            }
        }
        .navigationTitle("Map")
    }
}

private final class Pin: NSObject, MKAnnotation {
    let id: String
    let coordinate: CLLocationCoordinate2D
    init(_ id: String, _ c: Coordinate) {
        self.id = id
        coordinate = CLLocationCoordinate2D(latitude: c.latitude, longitude: c.longitude)
    }
}

private struct ClusterMap: NSViewRepresentable {
    let items: [MediaItem]
    let onPick: ([String]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeNSView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        let pins = items.map { Pin($0.id, $0.location!) }
        map.addAnnotations(pins)
        map.showAnnotations(pins, animated: false)
        return map
    }

    func updateNSView(_ map: MKMapView, context: Context) {}

    final class Coordinator: NSObject, MKMapViewDelegate {
        let onPick: ([String]) -> Void
        init(onPick: @escaping ([String]) -> Void) { self.onPick = onPick }

        func mapView(_ map: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard annotation is Pin else { return nil }
            let view = MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: "pin")
            view.clusteringIdentifier = "memory"
            view.markerTintColor = NSColor(Theme.coral)
            return view
        }

        func mapView(_ map: MKMapView, didSelect view: MKAnnotationView) {
            if let cluster = view.annotation as? MKClusterAnnotation {
                onPick(cluster.memberAnnotations.compactMap { ($0 as? Pin)?.id })
            } else if let pin = view.annotation as? Pin {
                onPick([pin.id])
            }
        }
    }
}

struct MissingView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading) {
            Text("Snapchat's history lists these, but no matching file was found. Check that you downloaded and unzipped every ZIP, then import again (File › Open Snapchat Export).")
                .foregroundStyle(.secondary)
                .padding([.top, .horizontal])
            List(Array(model.catalog.missing.enumerated()), id: \.offset) { _, entry in
                Label(entry.date.formatted(date: .long, time: .shortened),
                      systemImage: entry.kind == .video ? "video" : "photo")
            }
        }
        .navigationTitle("Missing files")
    }
}

@preconcurrency import AppKit
import AVKit
import SnapShelfCore
import SwiftUI

struct CullView: View {
    @EnvironmentObject private var model: AppModel
    @State private var ids: [String]?
    @State private var everything = false

    var body: some View {
        Group {
            if let ids, !ids.isEmpty {
                ReviewView(ids: ids, start: ids[0], asSheet: false)
                    .id(everything)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "checkmark.seal").font(.system(size: 48)).foregroundStyle(Theme.sunset)
                    Text("Nothing left to review.")
                    Button("Go through everything again") { everything = true; load() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("Cull")
        // A fixed list: items must not vanish while you step through them.
        .onAppear { load() }
    }

    private func load() {
        ids = model.catalog.items.filter { everything || $0.status == .unreviewed }.map(\.id)
    }
}

/// One item at a time, driven by the keyboard.
struct ReviewView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    let ids: [String]
    let asSheet: Bool
    @State private var index: Int
    @State private var monitor: Any?

    init(ids: [String], start: String, asSheet: Bool) {
        self.ids = ids
        self.asSheet = asSheet
        _index = State(initialValue: ids.firstIndex(of: start) ?? 0)
    }

    private var item: MediaItem? { ids.indices.contains(index) ? model.item(ids[index]) : nil }

    var body: some View {
        VStack(spacing: 0) {
            if let item {
                header(item)
                MediaView(item: item, startAt: startTime(item))
                    .id(item.id)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.black)
                controls(item)
            }
        }
        .onAppear { install() }
        .onDisappear {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }

    private func startTime(_ item: MediaItem) -> Double {
        if case .person(let id) = model.sidebar { return model.appearance(of: id, in: item.id) ?? 0 }
        return 0
    }

    private func header(_ item: MediaItem) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(item.date.formatted(date: .complete, time: item.dateSource == .history ? .shortened : .omitted))
                    .font(.headline)
                Text(subtitle(item)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if item.status == .kept { Label("Kept", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
            if item.status == .trashed { Label("Trash", systemImage: "trash.fill").foregroundStyle(.red) }
            if item.favorite { Image(systemName: "heart.fill").foregroundStyle(Theme.coral) }
            Text("\(index + 1) of \(ids.count)").monospacedDigit().foregroundStyle(.secondary)
            if asSheet { Button("Close") { dismiss() } }
        }
        .padding(12)
    }

    private func subtitle(_ item: MediaItem) -> String {
        var parts: [String] = []
        if let l = item.location {
            let city = model.cities.nearest(to: l)?.name
            parts.append((city ?? String(format: "%.3f, %.3f", l.latitude, l.longitude)) + (item.approximate ? " (approximate)" : ""))
        }
        if item.dateSource == .filename { parts.append("time unknown, date from file name") }
        let albums = model.catalog.albums.filter { item.albumIDs.contains($0.id) }.map(\.name)
        if !albums.isEmpty { parts.append(albums.joined(separator: ", ")) }
        return parts.joined(separator: " · ")
    }

    private func controls(_ item: MediaItem) -> some View {
        VStack(spacing: 6) {
            HStack {
                Button { step(-1) } label: { Image(systemName: "chevron.left") }
                Button("Trash (X)") { decide(.trashed) }
                Button("Favorite (F)") { model.toggleFavorite([item.id]) }
                Button("Keep (K)") { decide(.kept) }.buttonStyle(.borderedProminent)
                Button { step(1) } label: { Image(systemName: "chevron.right") }
            }
            if !model.catalog.albums.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(Array(model.catalog.albums.enumerated()), id: \.element.id) { n, album in
                            Toggle(n < 9 ? "\(n + 1) · \(album.name)" : album.name,
                                   isOn: Binding(get: { item.albumIDs.contains(album.id) },
                                                 set: { _ in model.toggle(album: album.id, for: [item.id]) }))
                                .toggleStyle(.button)
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
    }

    private func step(_ by: Int) {
        index = max(0, min(ids.count - 1, index + by))
    }

    private func decide(_ status: ReviewStatus) {
        guard let item else { return }
        model.setStatus(status, for: [item.id])
        step(1)
    }

    private func install() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            // Leave shortcuts and text fields alone.
            if !event.modifierFlags.intersection([.command, .control, .option]).isEmpty { return event }
            if event.window?.firstResponder is NSTextView { return event }
            // The grid's viewer owns the keys while it is open.
            if !asSheet && model.viewerStart != nil { return event }
            switch event.keyCode {
            case 123: step(-1)
            case 124: step(1)
            case 53 where asSheet: dismiss()
            default:
                switch event.charactersIgnoringModifiers?.lowercased() {
                case "k": decide(.kept)
                case "x": decide(.trashed)
                case "f": if let item { model.toggleFavorite([item.id]) }
                case let key?:
                    guard let n = Int(key), n >= 1, n <= model.catalog.albums.count, let item else { return event }
                    model.toggle(album: model.catalog.albums[n - 1].id, for: [item.id])
                default: return event
                }
            }
            return nil
        }
    }
}

struct MediaView: View {
    let item: MediaItem
    var startAt: Double = 0
    @State private var image: NSImage?
    @State private var overlay: NSImage?

    var body: some View {
        Group {
            if item.kind == .video {
                PlayerView(url: item.url, overlay: overlay, startAt: startAt)
            } else if let image {
                Image(nsImage: image).resizable().scaledToFit()
                    .overlay { if let overlay { Image(nsImage: overlay).resizable() } }
            } else {
                ProgressView()
            }
        }
        .task {
            let photo = item.kind == .photo ? item.url : nil
            let layer = item.overlayURL
            let loaded = await Task.detached(priority: .userInitiated) { () -> (NSImage?, NSImage?) in
                func load(_ url: URL) -> NSImage? {
                    Imaging.image(at: url, maxPixel: 1800).map {
                        NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height))
                    }
                }
                return (photo.flatMap(load), layer.flatMap(load))
            }.value
            (image, overlay) = loaded
        }
    }
}

/// AppKit's player, with Snapchat's caption layer on top of the video.
struct PlayerView: NSViewRepresentable {
    let url: URL
    let overlay: NSImage?
    let startAt: Double

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        let player = AVPlayer(url: url)
        view.player = player
        if startAt > 0.5 { player.seek(to: CMTime(seconds: startAt, preferredTimescale: 600)) }
        player.play()
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        guard let overlay, let container = view.contentOverlayView, container.subviews.isEmpty else { return }
        let layer = NSImageView(image: overlay)
        layer.imageScaling = .scaleProportionallyUpOrDown
        layer.frame = container.bounds
        layer.autoresizingMask = [.width, .height]
        layer.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        layer.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        container.addSubview(layer)
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player?.pause()
        view.player = nil
    }
}

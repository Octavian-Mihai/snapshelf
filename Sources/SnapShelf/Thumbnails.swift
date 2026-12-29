@preconcurrency import AppKit
import SnapShelfCore
import SwiftUI

/// Loads thumbnails off the main thread, a few at a time, and keeps them in memory.
actor Thumbnails {
    static let shared = Thumbnails()

    private let cache = NSCache<NSString, NSImage>()
    private var running = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init() { cache.countLimit = 3000 }

    func image(for item: MediaItem) async -> NSImage? {
        let key = item.id as NSString
        if let hit = cache.object(forKey: key) { return hit }
        await acquire()
        defer { release() }
        if Task.isCancelled { return nil }
        let image = await Task.detached(priority: .userInitiated) { () -> NSImage? in
            var base: CGImage?
            if item.kind == .photo {
                base = Imaging.image(at: item.url, maxPixel: 400)
            } else {
                base = Imaging.frame(Imaging.generator(for: item.url, maxPixel: 400), at: 0.1)
            }
            guard let base else { return nil }
            let overlay = item.overlayURL.flatMap { Imaging.image(at: $0, maxPixel: 400) }
            guard let merged = Imaging.composite(base, overlay: overlay) else { return nil }
            return NSImage(cgImage: merged, size: NSSize(width: merged.width, height: merged.height))
        }.value
        if let image { cache.setObject(image, forKey: key) }
        return image
    }

    private func acquire() async {
        if running < 6 { running += 1; return }
        await withCheckedContinuation { waiting.append($0) }
    }

    private func release() {
        if waiting.isEmpty { running -= 1 } else { waiting.removeLast().resume() }
    }
}

struct ThumbnailView: View {
    let item: MediaItem
    @State private var image: NSImage?

    var body: some View {
        Color.secondary.opacity(0.12)
            .aspectRatio(3 / 4, contentMode: .fit)
            .overlay {
                if let image {
                    Image(nsImage: image).resizable().scaledToFill()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .task(id: item.id) { image = await Thumbnails.shared.image(for: item) }
    }
}

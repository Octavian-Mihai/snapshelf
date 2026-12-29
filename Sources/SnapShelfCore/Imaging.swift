import AVFoundation
import CoreImage
import ImageIO

/// Shared image and video-frame loading.
public enum Imaging {
    /// Downsampled, orientation-corrected image.
    public static func image(at url: URL, maxPixel: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    public static func generator(for url: URL, maxPixel: Int) -> AVAssetImageGenerator {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxPixel, height: maxPixel)
        return generator
    }

    public static func duration(of url: URL) async -> Double {
        let time = try? await AVURLAsset(url: url).load(.duration)
        return time?.seconds ?? 0
    }

    public static func frame(_ generator: AVAssetImageGenerator, at seconds: Double) -> CGImage? {
        try? generator.copyCGImage(at: CMTime(seconds: seconds, preferredTimescale: 600), actualTime: nil)
    }

    /// Draws `overlay` (Snapchat's caption layer) stretched over `base`.
    public static func composite(_ base: CGImage, overlay: CGImage?) -> CGImage? {
        guard let overlay else { return base }
        let rect = CGRect(x: 0, y: 0, width: base.width, height: base.height)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: base.width, height: base.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(base, in: rect)
        context.draw(overlay, in: rect)
        return context.makeImage()
    }
}

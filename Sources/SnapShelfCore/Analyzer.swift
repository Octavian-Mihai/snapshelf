import CryptoKit
import Foundation
import Vision

/// Per-item analysis: content hash, visual fingerprint, labels, darkness, duration.
public enum Analyzer {
    public static func analyze(_ item: MediaItem) async -> Analysis? {
        guard let hash = hash(of: item) else { return nil }
        var frames: [CGImage] = []
        var duration: Double?
        if item.kind == .photo {
            if let image = Imaging.image(at: item.url, maxPixel: 640) { frames = [image] }
        } else {
            let seconds = await Imaging.duration(of: item.url)
            duration = seconds
            let generator = Imaging.generator(for: item.url, maxPixel: 640)
            frames = [0.1, 0.5, 0.9].compactMap { Imaging.frame(generator, at: seconds * $0) }
        }
        var labels = Set<String>()
        var print: [Float] = []
        for (i, frame) in frames.enumerated() {
            autoreleasepool {
                let classify = VNClassifyImageRequest()
                let feature = VNGenerateImageFeaturePrintRequest()
                feature.revision = VNGenerateImageFeaturePrintRequestRevision1
                let handler = VNImageRequestHandler(cgImage: frame)
                try? handler.perform(i == 0 ? [classify, feature] : [classify])
                for result in classify.results ?? [] where result.hasMinimumPrecision(0.7, forRecall: 0.01) && result.confidence > 0.1 {
                    labels.insert(result.identifier)
                }
                if i == 0, let observation = feature.results?.first as? VNFeaturePrintObservation {
                    print = normalized(floats(observation))
                }
            }
        }
        return Analysis(contentHash: hash, featurePrint: print, labels: labels.sorted(),
                        brightness: frames.map(brightness).max() ?? 0, duration: duration)
    }

    static func hash(of item: MediaItem) -> String? {
        var hasher = SHA256()
        for url in [item.url, item.overlayURL].compactMap({ $0 }) {
            guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? handle.close() }
            while let chunk = try? handle.read(upToCount: 1 << 20), !chunk.isEmpty {
                hasher.update(data: chunk)
            }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private static func floats(_ observation: VNFeaturePrintObservation) -> [Float] {
        observation.data.withUnsafeBytes { raw in
            observation.elementType == .float
                ? Array(raw.bindMemory(to: Float.self))
                : raw.bindMemory(to: Double.self).map(Float.init)
        }
    }

    public static func normalized(_ v: [Float]) -> [Float] {
        let length = v.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return length > 0 ? v.map { $0 / length } : v
    }

    /// Mean luminance, 0 (black) to 1 (white).
    static func brightness(_ image: CGImage) -> Double {
        var pixels = [UInt8](repeating: 0, count: 32 * 32)
        pixels.withUnsafeMutableBytes { buffer in
            let context = CGContext(data: buffer.baseAddress, width: 32, height: 32, bitsPerComponent: 8,
                                    bytesPerRow: 32, space: CGColorSpaceCreateDeviceGray(),
                                    bitmapInfo: CGImageAlphaInfo.none.rawValue)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: 32, height: 32))
        }
        return Double(pixels.reduce(0) { $0 + Int($1) }) / Double(pixels.count) / 255
    }
}

import CoreML
import Foundation
import Vision

public struct FaceRecord: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var itemID: String
    /// Seconds into the video, 0 for photos.
    public var time: Double
    /// Face rectangle, normalised with the origin at the bottom left (Vision's convention).
    public var box: [Double]
    public var embedding: [Float]
    public var quality: Double
    public var personID: UUID?
    /// Set when you move or remove a face, so regrouping leaves it alone.
    public var pinned = false

    public var rect: CGRect { CGRect(x: box[0], y: box[1], width: box[2], height: box[3]) }
}

public struct Person: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    public var name = ""
    public var hidden = false
    public init() {}
}

public struct FaceLibrary: Codable, Sendable {
    public var faces: [FaceRecord] = []
    public var people: [Person] = []
    public init() {}
}

/// Finds faces with Apple Vision and recognises them with SFace.
public final class FaceEngine: @unchecked Sendable {
    private let model: MLModel

    /// `package` is SFace.mlpackage; it is compiled on first use and cached.
    public init(package: URL, cache: URL) throws {
        let compiled = cache.appendingPathComponent("SFace.mlmodelc")
        if !FileManager.default.fileExists(atPath: compiled.path) {
            let built = try MLModel.compileModel(at: package)
            try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: built, to: compiled)
        }
        model = try MLModel(contentsOf: compiled)
    }

    /// Every face in a photo, or one entry per face tracked through a video.
    public func faces(in item: MediaItem) async -> [FaceRecord] {
        if item.kind == .photo {
            guard let image = Imaging.image(at: item.url, maxPixel: 1600) else { return [] }
            return detect(image).compactMap { record($0, itemID: item.id, time: 0) }
        }
        let duration = await Imaging.duration(of: item.url)
        let generator = Imaging.generator(for: item.url, maxPixel: 1280)
        let step = max(1.0, duration / 30)
        var tracks: [[FaceRecord]] = []
        var time = min(0.2, duration / 2)
        while time < duration {
            autoreleasepool {
                guard let frame = Imaging.frame(generator, at: time) else { return }
                for found in detect(frame) {
                    guard let face = record(found, itemID: item.id, time: time) else { continue }
                    // Follow a face that stayed roughly in place since the previous samples.
                    if let t = tracks.firstIndex(where: { track in
                        let last = track.last!
                        return last.time < time && time - last.time < step * 2.5
                            && overlap(last.rect, face.rect) > 0.25
                            && similarity(last.embedding, face.embedding) > 0.25
                    }) {
                        tracks[t].append(face)
                    } else {
                        tracks.append([face])
                    }
                }
            }
            time += step
        }
        return tracks.map { track in
            let best = track.sorted { $0.quality > $1.quality }.prefix(3)
            var face = best.first!
            face.embedding = Analyzer.normalized(best.dropFirst().reduce(face.embedding) { sum, f in
                zip(sum, f.embedding).map(+)
            })
            return face
        }
    }

    private func detect(_ image: CGImage) -> [(VNFaceObservation, CGImage, Double)] {
        let landmarks = VNDetectFaceLandmarksRequest()
        let handler = VNImageRequestHandler(cgImage: image)
        try? handler.perform([landmarks])
        let found = (landmarks.results ?? []).filter {
            $0.confidence > 0.5 && $0.boundingBox.width * CGFloat(image.width) >= 40
        }
        guard !found.isEmpty else { return [] }
        let quality = VNDetectFaceCaptureQualityRequest()
        quality.inputFaceObservations = found
        try? handler.perform([quality])
        return found.enumerated().map { i, face in
            (face, image, Double(quality.results?[safe: i]?.faceCaptureQuality ?? 0))
        }
    }

    private func record(_ found: (VNFaceObservation, CGImage, Double), itemID: String, time: Double) -> FaceRecord? {
        let (face, image, quality) = found
        guard let embedding = embed(face, in: image) else { return nil }
        let b = face.boundingBox
        let size = min(1, Double(b.width) * Double(image.width) / 160)
        return FaceRecord(itemID: itemID, time: time, box: [b.minX, b.minY, b.width, b.height],
                          embedding: embedding, quality: quality * 0.7 + size * 0.3)
    }

    /// Where ArcFace-style models expect eyes, nose and mouth corners in a 112 px crop (origin top left).
    static let template: [CGPoint] = [
        CGPoint(x: 38.2946, y: 51.6963), CGPoint(x: 73.5318, y: 51.5014), CGPoint(x: 56.0252, y: 71.7366),
        CGPoint(x: 41.5493, y: 92.3655), CGPoint(x: 70.7299, y: 92.2041),
    ]

    private func landmarkPoints(_ face: VNFaceObservation, size: CGSize) -> [CGPoint]? {
        guard let marks = face.landmarks, let left = marks.leftEye, let right = marks.rightEye,
              let nose = marks.noseCrest ?? marks.nose, let lips = marks.outerLips else { return nil }
        // Vision's points have a bottom-left origin.
        func points(_ region: VNFaceLandmarkRegion2D) -> [CGPoint] {
            region.pointsInImage(imageSize: size).map { CGPoint(x: $0.x, y: size.height - $0.y) }
        }
        func mean(_ p: [CGPoint]) -> CGPoint {
            CGPoint(x: p.map(\.x).reduce(0, +) / CGFloat(p.count), y: p.map(\.y).reduce(0, +) / CGFloat(p.count))
        }
        let eyes = [mean(points(left)), mean(points(right))].sorted { $0.x < $1.x }
        let mouth = points(lips)
        guard let mouthLeft = mouth.min(by: { $0.x < $1.x }), let mouthRight = mouth.max(by: { $0.x < $1.x }),
              let tip = points(nose).max(by: { $0.y < $1.y }) else { return nil }
        return [eyes[0], eyes[1], tip, mouthLeft, mouthRight]
    }

    /// Least-squares rotation, scale and shift mapping `from` onto `to`.
    static func similarityTransform(from: [CGPoint], to: [CGPoint]) -> CGAffineTransform {
        let n = CGFloat(from.count)
        let fx = from.map(\.x).reduce(0, +) / n, fy = from.map(\.y).reduce(0, +) / n
        let tx = to.map(\.x).reduce(0, +) / n, ty = to.map(\.y).reduce(0, +) / n
        var a: CGFloat = 0, b: CGFloat = 0, norm: CGFloat = 0
        for (p, q) in zip(from, to) {
            let x = p.x - fx, y = p.y - fy, u = q.x - tx, v = q.y - ty
            a += x * u + y * v
            b += x * v - y * u
            norm += x * x + y * y
        }
        a /= max(norm, 1e-6)
        b /= max(norm, 1e-6)
        return CGAffineTransform(a: a, b: b, c: -b, d: a, tx: tx - (a * fx - b * fy), ty: ty - (b * fx + a * fy))
    }

    /// The 112 px crop with the five points moved onto the template.
    static func alignedCrop(_ image: CGImage, points: [CGPoint]) -> CGContext? {
        let size = CGSize(width: image.width, height: image.height)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: 112, height: 112, bitsPerComponent: 8, bytesPerRow: 112 * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        let transform = similarityTransform(from: points, to: template)
        // Work in top-left coordinates, then flip the image back upright when drawing it.
        context.translateBy(x: 0, y: 112)
        context.scaleBy(x: 1, y: -1)
        context.concatenate(transform)
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(origin: .zero, size: size))
        return context
    }

    private func embed(_ face: VNFaceObservation, in image: CGImage) -> [Float]? {
        guard let points = landmarkPoints(face, size: CGSize(width: image.width, height: image.height)),
              let context = Self.alignedCrop(image, points: points) else { return nil }
        guard let data = context.data,
              let input = try? MLMultiArray(shape: [1, 3, 112, 112], dataType: .float32) else { return nil }
        let pixels = data.bindMemory(to: UInt8.self, capacity: 112 * 112 * 4)
        let values = input.dataPointer.bindMemory(to: Float32.self, capacity: 3 * 112 * 112)
        for i in 0..<(112 * 112) {
            for channel in 0..<3 {
                values[channel * 112 * 112 + i] = Float32(pixels[i * 4 + channel])
            }
        }
        guard let features = try? MLDictionaryFeatureProvider(dictionary: ["image": input]),
              let output = try? model.prediction(from: features),
              let array = output.featureValue(for: "embedding")?.multiArrayValue else { return nil }
        return Analyzer.normalized((0..<array.count).map { array[$0].floatValue })
    }

    private func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let i = a.intersection(b)
        guard !i.isNull else { return 0 }
        let area = i.width * i.height
        return area / (a.width * a.height + b.width * b.height - area)
    }
}

/// Cosine similarity of two unit vectors.
public func similarity(_ a: [Float], _ b: [Float]) -> Float {
    var sum: Float = 0
    for i in 0..<min(a.count, b.count) { sum += a[i] * b[i] }
    return sum
}

public enum FaceClustering {
    static let join: Float = 0.45
    static let merge: Float = 0.55
    static let goodQuality = 0.35

    /// Assigns unpinned, unassigned faces to people. Existing names and manual fixes stay.
    public static func cluster(_ library: inout FaceLibrary) {
        var sums: [UUID: [Float]] = [:]
        for face in library.faces {
            guard let id = face.personID else { continue }
            sums[id] = sums[id].map { zip($0, face.embedding).map(+) } ?? face.embedding
        }
        var centres = sums.mapValues(Analyzer.normalized)
        let order = library.faces.indices
            .filter { library.faces[$0].personID == nil && !library.faces[$0].pinned }
            .sorted { library.faces[$0].quality > library.faces[$1].quality }
        for i in order {
            let face = library.faces[i]
            let best = centres.map { ($0.key, similarity($0.value, face.embedding)) }.max { $0.1 < $1.1 }
            if let best, best.1 >= join {
                library.faces[i].personID = best.0
                sums[best.0] = zip(sums[best.0]!, face.embedding).map(+)
                centres[best.0] = Analyzer.normalized(sums[best.0]!)
            } else if face.quality >= goodQuality {
                let person = Person()
                library.people.append(person)
                library.faces[i].personID = person.id
                sums[person.id] = face.embedding
                centres[person.id] = face.embedding
            }
        }
        // Merge unnamed groups that turned out to be the same face.
        var changed = true
        while changed {
            changed = false
            let unnamed = library.people.filter { $0.name.isEmpty && !$0.hidden && centres[$0.id] != nil }
            for person in unnamed {
                guard let centre = centres[person.id] else { continue }
                let best = centres.filter { $0.key != person.id }
                    .map { ($0.key, similarity($0.value, centre)) }.max { $0.1 < $1.1 }
                if let best, best.1 >= merge {
                    move(&library, from: person.id, to: best.0)
                    sums[best.0] = zip(sums[best.0]!, sums[person.id]!).map(+)
                    centres[best.0] = Analyzer.normalized(sums[best.0]!)
                    centres[person.id] = nil
                    changed = true
                }
            }
        }
        let used = Set(library.faces.compactMap(\.personID))
        library.people.removeAll { !used.contains($0.id) }
    }

    public static func move(_ library: inout FaceLibrary, from: UUID, to: UUID) {
        for i in library.faces.indices where library.faces[i].personID == from {
            library.faces[i].personID = to
        }
        library.people.removeAll { $0.id == from }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

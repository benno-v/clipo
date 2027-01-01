@preconcurrency import AVFoundation
import CoreImage
import Vision

/// Finds good moments for a thumbnail: one where you look your best, and one with something to see on your screen. macOS
/// does the looking, on this Mac. Every moment is in seconds on the take's clock, like the lines of a cut.
enum GoodFrames {
    /// How many moments it looks at, and how many of those you can go through.
    static let looks = 48, most = 12

    // MARK: - You

    /// The moments where you look your best, the best one first.
    static func faces(in recording: DirectableRecording) async -> [Double] {
        guard let camera = recording.webcam, let length = await length(of: camera) else { return [] }
        var found: [(t: Double, good: Double)] = []
        await look(through: camera, at: (0..<looks).map { length * (Double($0) + 0.5) / Double(looks) }, width: 960, near: 0.5) { t, image in
            // Without a face in it, it can still be the only thing there is.
            let face = face(in: image), isWhole = face.map { $0.box.maxY + $0.box.height * hair < 1 } ?? false
            found.append((t + recording.webcamOffset, (face?.good ?? -1) - (isWhole ? 0 : 0.2)))
        }
        return best(found)
    }

    /// You at this moment, cut out when this Mac can do that.
    static func you(at t: Double, in recording: DirectableRecording) async -> Thumbnail.Face? {
        guard let camera = recording.webcam, let image = await picture(of: camera, at: t - recording.webcamOffset) else { return nil }
        return you(in: image, mirror: recording.mirror)
    }

    static func you(in image: CGImage, mirror: Bool) -> Thumbnail.Face? {
        // A little more life in it, because a small picture looks flatter than a big one.
        var lively = CIImage(cgImage: image).applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.1, kCIInputContrastKey: 1.05])
        if mirror { lively = lively.oriented(.upMirrored) }
        guard let photo = Thumbnail.bench.flat(lively, space: image.colorSpace) else { return nil }
        let wide = Double(photo.width), high = Double(photo.height)
        // When macOS sees no face, you are probably in the middle.
        let box = face(in: photo)?.box ?? CGRect(x: 0.4, y: 0.35, width: 0.2, height: 0.36)
        var head = CGRect(x: box.minX * wide, y: (1 - box.maxY - box.height * hair) * high, width: box.width * wide, height: box.height * (1 + hair) * high)
        var you: CGImage?
        if let (person, top) = cutOut(photo, head: head) {
            you = person
            // Now it is certain where your hair starts.
            head = CGRect(x: head.minX, y: top, width: head.width, height: max(head.maxY - top, 1))
        }
        head.origin.y = max(head.minY, 0)
        return Thumbnail.Face(photo: photo, person: you, head: head)
    }

    /// What macOS calls a face starts at your forehead. This much comes on top of it, as a share of the face.
    private static let hair = 0.35

    /// Where the biggest face is, and how good it looks. Vision counts from the bottom left, from 0 to 1.
    private static func face(in image: CGImage) -> (box: CGRect, good: Double)? {
        let request = VNDetectFaceCaptureQualityRequest()
        try? VNImageRequestHandler(cgImage: image).perform([request])
        return request.results?.max { $0.boundingBox.height < $1.boundingBox.height }.map { ($0.boundingBox, Double($0.faceCaptureQuality ?? 0)) }
    }

    /// The photo with only you in it, and where the top of your head is. nil when that didn't work.
    private static func cutOut(_ photo: CGImage, head: CGRect) -> (person: CGImage, top: Double)? {
        let request = VNGeneratePersonSegmentationRequest()
        request.qualityLevel = .accurate
        request.outputPixelFormat = kCVPixelFormatType_OneComponent8
        try? VNImageRequestHandler(cgImage: photo).perform([request])
        guard let mask = request.results?.first?.pixelBuffer, let top = top(of: mask, head: head, photo: CGSize(width: photo.width, height: photo.height)) else { return nil }
        let whole = CIImage(cgImage: photo), small = CIImage(cvPixelBuffer: mask)
        // A little tighter than macOS makes it, so nothing of the room is left around you.
        let shape = small.transformed(by: CGAffineTransform(scaleX: whole.extent.width / small.extent.width, y: whole.extent.height / small.extent.height))
            .applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 1.8, y: 0, z: 0, w: 0), "inputBiasVector": CIVector(x: -0.6, y: 0, z: 0, w: 0)])
            .applyingFilter("CIColorClamp")
        let person = whole.applyingFilter("CIBlendWithRedMask", parameters: [kCIInputBackgroundImageKey: CIImage.empty(), kCIInputMaskImageKey: shape])
        return Thumbnail.bench.flat(person, whole.extent, space: photo.colorSpace).map { ($0, top) }
    }

    /// The first row of the mask, from the top, with your head in it. nil when there is hardly anybody where your head should be.
    private static func top(of mask: CVPixelBuffer, head: CGRect, photo: CGSize) -> Double? {
        CVPixelBufferLockBaseAddress(mask, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(mask, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(mask)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let wide = CVPixelBufferGetWidth(mask), high = CVPixelBufferGetHeight(mask), row = CVPixelBufferGetBytesPerRow(mask)
        let across = Double(wide) / photo.width, down = Double(high) / photo.height
        let left = max(0, Int(head.minX * across)), right = min(wide, Int(head.maxX * across)), middle = Int(head.midY * down)
        guard left < right, (0..<high).contains(middle) else { return nil }
        /// How much of a row between your ears is you.
        func you(_ y: Int) -> Double { Double((left..<right).reduce(0) { $0 + (base[y * row + $1] > 127 ? 1 : 0) }) / Double(right - left) }
        guard you(middle) > 0.5, let first = (0...middle).first(where: { you($0) > 0.15 }) else { return nil }
        return Double(first) / down
    }

    // MARK: - Your screen

    /// The moments with the most to see, the best one first: just after you clicked something, or stopped at it.
    static func screens(in recording: DirectableRecording, lines: [TakeLine], mouse: MouseTrack) async -> [Double] {
        guard let length = await length(of: recording.screen) else { return [] }
        var found: [(t: Double, good: Double)] = []
        await look(through: recording.screen, at: moments(lines, length: length), width: 1280, near: 0.1) { t, image in
            found.append((t, close(image, near: mouse.position(at: t), points: mouse.across).good))
        }
        return best(found)
    }

    /// What you were showing at this moment, close up.
    static func screen(at t: Double, in recording: DirectableRecording, mouse: MouseTrack) async -> CGImage? {
        await picture(of: recording.screen, at: t).map { close($0, near: mouse.position(at: t), points: mouse.across).image }
    }

    /// Where to look: a second after every click and every stop, or else halfway through the lines.
    static func moments(_ lines: [TakeLine], length: Double) -> [Double] {
        let places = lines.flatMap(\.places).map(\.t).sorted()
        // Before the next click it still looks the way this one left it.
        var moments = places.enumerated().map { i, t in min(t + 1, i + 1 < places.count ? max(t, places[i + 1] - 0.1) : .infinity) }
        if moments.isEmpty { moments = lines.map { ($0.start + $0.end) / 2 } }
        moments = moments.map { min(max($0, 0), max(length - 0.1, 0)) }
        let step = max(1, Double(moments.count) / Double(looks / 2))
        return stride(from: 0, to: Double(moments.count), by: step).map { moments[Int($0)] }
    }

    /// The best part of a picture of your screen, and how much there is to see on it.
    static func close(_ image: CGImage, near pointer: CGPoint?, points: Double) -> (image: CGImage, good: Double) {
        guard let map = ScreenPart.Map(image) else { return (image, 0) }
        let (part, good) = ScreenPart.best(on: map, near: pointer, points: points), wide = Double(image.width), high = Double(image.height)
        return (image.cropping(to: CGRect(x: part.minX * wide, y: part.minY * high, width: part.width * wide, height: part.height * high)) ?? image, good)
    }

    // MARK: - Pictures

    /// The best ones first, and none at nearly the same moment.
    static func best(_ found: [(t: Double, good: Double)]) -> [Double] {
        found.sorted { $0.good > $1.good }.reduce(into: []) { best, next in
            if best.count < most, !best.contains(where: { abs($0 - next.t) < 2 }) { best.append(next.t) }
        }
    }

    private static func length(of file: URL) async -> Double? {
        guard let seconds = try? await AVURLAsset(url: file).load(.duration).seconds, seconds.isFinite, seconds > 0 else { return nil }
        return seconds
    }

    private static func generator(_ file: URL, near: Double) -> AVAssetImageGenerator {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: file))
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = CMTime(seconds: near, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: near, preferredTimescale: 600)
        return generator
    }

    private static func picture(of file: URL, at t: Double) async -> CGImage? {
        try? await generator(file, near: 0.02).image(at: CMTime(seconds: max(t, 0), preferredTimescale: 600)).image
    }

    /// Goes through small pictures of a video. Some are saved whole and the ones in between are worked out from those, so
    /// it goes a lot faster when a moment may be a little off.
    private static func look(through file: URL, at moments: [Double], width: Double, near: Double, _ use: (Double, CGImage) -> Void) async {
        let generator = generator(file, near: near)
        generator.maximumSize = CGSize(width: width, height: width)
        for await picture in generator.images(for: moments.map { CMTime(seconds: $0, preferredTimescale: 600) }) {
            if Task.isCancelled { return }
            if case .success(_, let image, let t) = picture { autoreleasepool { use(t.seconds, image) } }
        }
    }
}

extension ScreenPart.Map {
    init?(_ image: CGImage) {
        let wide = Self.columns * 4, rows = max(1, Int((Double(Self.columns * image.height) / Double(max(image.width, 1))).rounded())), high = rows * 4
        guard let ctx = CGContext(data: nil, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: wide, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: wide, height: high))
        // Copied, because what it was drawn in can be gone by the time it is read.
        let dots = withExtendedLifetime(ctx) { ctx.data.map { Array(UnsafeRawBufferPointer(start: $0, count: wide * high)) } }
        guard let dots else { return nil }
        self.init(rows: rows) { dots[$1 * wide + $0] }
    }
}

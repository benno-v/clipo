import AppKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// Draws the thumbnail: the picture that people see before they press play. There are three ways to put it together, in
/// the shape that each place wants. Every size in here is a share of the whole, so it looks the same small and big.
enum Thumbnail {
    /// What comes into it. Nothing in here changes after it is made, so it is safe to hand from one part of the app to another.
    struct Parts: @unchecked Sendable {
        var face: Face?
        /// The part of your screen that you were showing.
        var screen: CGImage?
    }

    struct Face: @unchecked Sendable {
        /// A whole picture from the camera, the same way round as in the video.
        var photo: CGImage
        /// The same picture with only you in it. nil when this Mac couldn't cut you out.
        var person: CGImage?
        /// From the top of your hair to your chin, in pixels from the top left of the photo.
        var head: CGRect
    }

    /// Core Image, which can be used from everywhere at once. It leaves colours as they are.
    struct Bench: @unchecked Sendable {
        let context = CIContext(options: [.workingColorSpace: NSNull(), .cacheIntermediates: false])

        func flat(_ image: CIImage, _ area: CGRect? = nil, space: CGColorSpace? = nil) -> CGImage? {
            context.createCGImage(image, from: area ?? image.extent, format: .RGBA8, colorSpace: space ?? CGColorSpace(name: CGColorSpace.sRGB))
        }
    }

    static let bench = Bench()

    /// What each place asks for, in pixels.
    static func size(_ role: PostFolder.Role, _ format: VideoFormat) -> CGSize {
        switch role {
        case .youTubePicture: format == .wide ? CGSize(width: 3840, height: 2160) : CGSize(width: 2160, height: 3840)
        case .xPicture: format == .wide ? CGSize(width: 1600, height: 900) : CGSize(width: 1080, height: 1920)
        case .substackPicture: CGSize(width: 1456, height: 1048)
        case .xArticlePicture: CGSize(width: 2500, height: 1000)
        case .youTubeText, .substackText, .xPosts, .xArticle: .zero
        }
    }

    /// Changes as soon as something does that you can see on it. Until then there is nothing to draw again.
    static func fingerprint(of picture: Post.Picture, look: Look, format: VideoFormat) -> String {
        let seen = [picture.design.rawValue, picture.words, (picture.accent ?? look.accent).rawValue, look.font, format.rawValue]
        return Fingerprint.of(Data((seen + [picture.face, picture.screen].map { $0.map { "\($0)" } ?? "none" }).joined(separator: "\n").utf8))
    }

    static func draw(_ picture: Post.Picture, _ parts: Parts, look: Look, size: CGSize) -> CGImage? {
        guard size.width >= 1, size.height >= 1, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ThumbnailPainter(pen: Pen(ctx: ctx), parts: parts, words: Pen.nice(picture.words), look: look, accent: Ink.accent(picture.accent ?? look.accent),
                         w: size.width, h: size.height).draw(picture.design)
        return ctx.makeImage()
    }

    /// As a JPG of at most about 2 MB, which every place takes, also from a phone.
    static func jpeg(_ image: CGImage) -> Data? {
        for quality in [0.92, 0.85, 0.75, 0.65, 0.5] {
            guard let data = jpeg(image, quality: quality) else { return nil }
            if data.count <= 2_000_000 || quality == 0.5 { return data }
        }
        return nil
    }

    static func jpeg(_ image: CGImage, quality: Double) -> Data? {
        let data = NSMutableData()
        guard let file = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(file, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(file) ? data as Data : nil
    }

    /// A small copy of one that is in a folder.
    static func small(_ file: URL, longest: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: longest]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    // MARK: - Pieces

    /// The shape of somebody who was cut out, in one colour and that many pixels wider on every side. Single hairs don't
    /// count, because an edge around those looks like dust.
    static func outline(of person: CGImage, wider: Double, _ colour: CGColor) -> (image: CGImage, extra: Double)? {
        let extra = wider.rounded(.up) + 2, shape = CIImage(cgImage: person), area = shape.extent.insetBy(dx: -extra, dy: -extra)
        let calm = shape.clampedToExtent().applyingGaussianBlur(sigma: wider * 0.6)
            .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 5), "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: -2)])
            .applyingFilter("CIColorClamp")
        let grown = calm.applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: wider])
        let filled = CIImage(color: CIColor(cgColor: colour)).cropped(to: area)
            .applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: grown])
        return bench.flat(filled, area).map { ($0, extra) }
    }

    /// Small and out of focus. Made big again it is a calm background.
    static func soft(_ image: CGImage) -> CGImage? {
        let whole = CIImage(cgImage: image), scale = 320 / max(whole.extent.width, whole.extent.height, 1)
        let small = whole.transformed(by: CGAffineTransform(scaleX: scale, y: scale), highQualityDownsample: true)
        return bench.flat(small.clampedToExtent().applyingGaussianBlur(sigma: 9).cropped(to: small.extent.insetBy(dx: 1, dy: 1)), space: image.colorSpace)
    }

    /// A picture in another shape: what is in the middle of it, or from 0, what it starts with at the top left.
    static func part(of image: CGImage, across shape: Double, from start: Double = 0.5) -> CGImage {
        let w = Double(image.width), h = Double(image.height), wide = min(w, h * shape), high = min(h, w / shape)
        return image.cropping(to: CGRect(x: (w - wide) * start, y: (h - high) * start, width: wide, height: high)) ?? image
    }
}

private struct ThumbnailPainter {
    let pen: Pen
    let parts: Thumbnail.Parts
    let words: String
    let look: Look
    let accent: CGColor
    let w: Double
    let h: Double

    private var all: CGRect { CGRect(x: 0, y: 0, width: w, height: h) }
    /// The shortest side. Edges and shadows go by it.
    private var side: Double { min(w, h) }
    private var isTall: Bool { h > w }
    /// So wide that the words get two lines at most.
    private var isBanner: Bool { w / h > 2 }
    private static let pure = Ink.colour(1, 1, 1)
    /// How high your head or your photo is. In a picture that is less wide there is less room for it next to the words.
    private func high(tall: Double, banner: Double, usual: Double) -> Double { h * (isTall ? tall : isBanner ? banner : usual * min(1, w / h / 1.6)) }

    func draw(_ design: Post.Picture.Design) {
        switch design {
        case .bold: bold()
        case .window: window()
        case .photo: photo()
        }
    }

    // MARK: - The three looks

    /// Big words on your colour, with you next to them.
    private func bold() {
        let head = high(tall: 0.27, banner: 0.62, usual: 0.55), top = isTall ? h * 0.47 : isBanner ? h * 0.09 : h * 0.65 - head
        let middle = CGPoint(x: (isTall ? 0.5 : isBanner ? 0.78 : 0.755) * w, y: top + head * 0.6)
        pen.fill(all, accent)
        pen.glow(Self.pure.at(0.75), at: middle, radius: side * 0.85, in: all)
        for far in [0.62, 0.78, 0.94] { pen.ring(middle, radius: side * far, Ink.void.at(0.09), width: side * 0.004) }
        if let face = parts.face {
            draw(face, at: middle.x, top: top, head: head, edge: side * 0.009, Self.pure)
        } else if isTall {
            screen(at(0.07, 0.47), at(1.04, 0.44), at(0.1, 0.92), Self.pure)
        } else if isBanner {
            screen(at(0.56, 0.12), at(1.03, 0.05), at(0.585, 0.95), Self.pure)
        } else {
            screen(at(0.53, 0.2), at(1.06, 0.13), at(0.555, 0.82), Self.pure)
        }
        let box = isTall ? area(0.07, 0.1, 0.86, 0.33) : area(0.05, 0.1, (isBanner ? 0.52 : 0.47) - (parts.face == nil ? 0.04 : 0), 0.8)
        write(words.uppercased(), in: box, most: h * (isTall ? 0.16 : isBanner ? 0.42 : 0.34), step: 0.98, spaced: -0.025) { _ in Ink.void }
    }

    /// Your screen in a window, you in front of it, and the words on tape.
    private func window() {
        backdrop(parts.screen ?? parts.face?.photo, dark: 0.68)
        let head = high(tall: 0.24, banner: 0.58, usual: 0.5), top = isTall ? h * 0.56 : isBanner ? h * 0.14 : h * 0.68 - head
        let middle = CGPoint(x: (isTall ? 0.64 : isBanner ? 0.83 : 0.79) * w, y: top + head * 0.5)
        pen.glow(accent.at(0.55), at: middle, radius: side * 0.75, in: all)
        if let face = parts.face {
            if isTall {
                screen(at(0.07, 0.3), at(1.02, 0.27), at(0.1, 0.62), accent)
            } else if isBanner {
                screen(at(0.05, 0.1), at(0.6, 0.03), at(0.075, 0.98), accent)
            } else {
                screen(at(0.045, 0.075), at(0.66, 0.02), at(0.075, 0.8), accent)
            }
            draw(face, at: middle.x, top: top, head: head, edge: side * 0.007, accent)
        } else if isTall {
            // Without you there is room for more of your screen.
            screen(at(0.07, 0.3), at(1.02, 0.27), at(0.1, 0.88), accent)
        } else if isBanner {
            screen(at(0.36, 0.08), at(0.94, 0.01), at(0.385, 1), accent)
        } else {
            screen(at(0.17, 0.09), at(0.95, 0.04), at(0.195, 0.93), accent)
        }
        tape()
    }

    /// One picture from the camera, dark where the words are.
    private func photo() {
        backdrop(parts.face?.photo ?? parts.screen, dark: 0.2)
        // Where it starts to get lighter, and where all of it can be seen.
        var dark = isTall ? (0.3, 0.64) : (0.18, 0.68)
        if let face = parts.face {
            let head = high(tall: 0.27, banner: 0.72, usual: 0.58)
            let spot = place(face, at: (isTall ? 0.5 : isBanner ? 0.76 : 0.735) * w, top: isTall ? h * 0.5 : isBanner ? h * 0.06 : h * 0.67 - head, head: head)
            // Where the photo ends, the room goes over into the calm copy of it. Your hair stays the way it is.
            let deep = spot.width * 0.16, hair = face.head.minY * spot.width / Double(max(face.photo.width, 1)), person = face.isCutOff ? nil : face.person
            pen.ctx.saveGState()
            pen.ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            pen.put(face.photo, in: spot)
            fade(spot, top: person != nil || face.isCutOff ? deep : min(max(hair, deep * 0.3), deep))
            if let person { pen.put(person, in: spot) }
            fade(spot, sides: deep)
            pen.ctx.endTransparencyLayer()
            pen.ctx.restoreGState()
        } else if let screen = parts.screen {
            // Most screens are light, and then nobody can read white words on it. So it starts next to them.
            let spot = isTall ? area(0, 0.44, 1, 0.56) : area(0.5, 0, 0.5, 1)
            pen.put(Thumbnail.part(of: screen, across: spot.width / spot.height, from: 0), in: spot)
            dark = isTall ? (0.44, 0.52) : (0.5, 0.6)
        }
        pen.shade(Ink.void.at(0.95), from: isTall ? at(0, dark.0) : at(dark.0, 0), to: isTall ? at(0, dark.1) : at(dark.1, 0), in: all)
        let box = isTall ? area(0.08, 0.1, 0.84, 0.34) : area(0.055, 0.12, isBanner ? 0.48 : 0.45, 0.76)
        let (top, size) = write(words, in: box, most: h * (isTall ? 0.14 : isBanner ? 0.36 : 0.27), step: 1.02, spaced: -0.012) { $0 ? accent : Ink.white }
        if !words.isEmpty { pen.fill(CGRect(x: box.minX + size * 0.03, y: top - size * 0.14, width: size * 0.9, height: size * 0.075), accent) }
    }

    private func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * w, y: y * h) }
    private func area(_ x: Double, _ y: Double, _ wide: Double, _ high: Double) -> CGRect { CGRect(x: x * w, y: y * h, width: wide * w, height: high * h) }

    // MARK: - You

    /// Where your photo goes so that your head is in the right place. Nothing may show under you, so when the photo ends
    /// too soon you get a little bigger, and otherwise you go down.
    private func place(_ face: Thumbnail.Face, at x: Double, top: Double, head: Double) -> CGRect {
        let wide = Double(face.photo.width), high = Double(face.photo.height), usual = head / max(face.head.height, 1)
        let scale = min(max(usual, (h - top) / max(high - face.head.minY, 1)), usual * 1.3)
        var y = max(top - face.head.minY * scale, h - high * scale)
        // The camera left out the top of your head. That looks meant at the edge of the picture, and nowhere else.
        if face.isCutOff, !isTall { y = min(y, 0) }
        return CGRect(x: x - face.head.midX * scale, y: y, width: wide * scale, height: high * scale)
    }

    /// You, with an even edge around you.
    private func draw(_ face: Thumbnail.Face, at x: Double, top: Double, head: Double, edge: Double, _ colour: CGColor) {
        guard let person = face.person, !face.isCutOff || !isTall else { return card(face, at: x, edge: edge, colour) }
        let spot = place(face, at: x, top: top, head: head), scale = spot.width / Double(max(person.width, 1))
        pen.ctx.saveGState()
        pen.ctx.setShadow(offset: CGSize(width: 0, height: -side * 0.012), blur: side * 0.05, color: Ink.black.at(0.55))
        pen.ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        if let outline = Thumbnail.outline(of: person, wider: edge / scale, colour) {
            pen.put(outline.image, in: spot.insetBy(dx: -outline.extra * scale, dy: -outline.extra * scale))
            // You only show inside that edge, so no loose hair sticks out of it.
            pen.ctx.setBlendMode(.sourceAtop)
        }
        pen.put(person, in: spot)
        pen.ctx.setBlendMode(.normal)
        // Where the photo ends you would be cut off straight.
        fade(spot, sides: spot.width * 0.08)
        pen.ctx.endTransparencyLayer()
        pen.ctx.restoreGState()
    }

    /// Your photo on a card that is a little tilted, for when this Mac can't cut you out.
    private func card(_ face: Thumbnail.Face, at x: Double, edge: Double, _ colour: CGColor) {
        let high = high(tall: 0.4, banner: 0.76, usual: 0.76), wide = high * (isTall ? 1.05 : 0.84)
        let photo = CGSize(width: face.photo.width, height: face.photo.height)
        // From a little above your head to your shoulders.
        let tall = min(face.head.height * 1.75, photo.height, photo.width * high / wide), across = tall * wide / high
        let left = min(max(face.head.midX - across / 2, 0), photo.width - across)
        let top = min(max(face.head.minY - face.head.height * 0.25, 0), photo.height - tall)
        guard let part = face.photo.cropping(to: CGRect(x: left, y: top, width: across, height: tall)) else { return }
        let spot = CGRect(x: -wide / 2, y: -high / 2, width: wide, height: high), round = side * 0.03
        pen.ctx.saveGState()
        pen.ctx.translateBy(x: min(x, w - wide * 0.56), y: isTall ? h * 0.72 : h * 0.5)
        pen.ctx.rotate(by: 0.045)
        pen.lifted(side * 0.07) { pen.fill(spot.insetBy(dx: -edge, dy: -edge), radius: round + edge, colour) }
        pen.inside(spot, radius: round) { pen.put(part, in: spot) }
        pen.ctx.restoreGState()
    }

    /// Takes away the hard edge where a photo ends inside the picture, over this many pixels.
    private func fade(_ spot: CGRect, sides: Double = 0, top: Double = 0) {
        pen.ctx.setBlendMode(.destinationOut)
        if sides > 0, spot.minX > 0 {
            pen.shade(Ink.black, from: CGPoint(x: spot.minX, y: 0), to: CGPoint(x: spot.minX + sides, y: 0), in: CGRect(x: 0, y: 0, width: spot.minX + sides, height: h))
        }
        if sides > 0, spot.maxX < w {
            pen.shade(Ink.black, from: CGPoint(x: spot.maxX, y: 0), to: CGPoint(x: spot.maxX - sides, y: 0), in: CGRect(x: spot.maxX - sides, y: 0, width: w - spot.maxX + sides, height: h))
        }
        if top > 0, spot.minY > 0 {
            pen.shade(Ink.black, from: CGPoint(x: 0, y: spot.minY), to: CGPoint(x: 0, y: spot.minY + top), in: CGRect(x: 0, y: 0, width: w, height: spot.minY + top))
        }
        pen.ctx.setBlendMode(.normal)
    }

    // MARK: - Your screen

    /// The same picture over everything, dark and out of focus.
    private func backdrop(_ image: CGImage?, dark: Double) {
        pen.fill(all, Ink.void)
        if let image, let soft = Thumbnail.soft(Thumbnail.part(of: image, across: w / h)) { pen.put(soft, in: all) }
        pen.fill(all, Ink.void.at(dark))
    }

    /// A window that is a little tilted, from its top left corner to its top right and its bottom left.
    private func screen(_ corner: CGPoint, _ right: CGPoint, _ below: CGPoint, _ edge: CGColor) {
        guard let screen = parts.screen else { return }
        let across = hypot(right.x - corner.x, right.y - corner.y), down = hypot(below.x - corner.x, below.y - corner.y)
        let flat = CGRect(x: 0, y: 0, width: across, height: down), round = across * 0.018
        pen.ctx.saveGState()
        pen.ctx.concatenate(CGAffineTransform(a: (right.x - corner.x) / across, b: (right.y - corner.y) / across, c: (below.x - corner.x) / down,
                                              d: (below.y - corner.y) / down, tx: corner.x, ty: corner.y))
        pen.lifted(side * 0.08) { pen.fill(flat, radius: round, Ink.black) }
        pen.inside(flat, radius: round) { pen.put(Thumbnail.part(of: screen, across: across / down, from: 0), in: flat) }
        pen.outline(flat, radius: round, edge, width: side * 0.007)
        pen.ctx.restoreGState()
    }

    // MARK: - The words

    private func font(_ size: Double) -> NSFont { Lettering.font(look.font, size: size, weight: .black) }

    /// The words as big as they fit in this box. The last row can have another colour. Returns where they start, and how big they are.
    @discardableResult
    private func write(_ text: String, in box: CGRect, most: Double, step: Double, spaced: Double, colour: (_ isLast: Bool) -> CGColor) -> (top: Double, size: Double) {
        let size = Pen.fit(text, most, spaced: spaced, width: box.width, rows: isBanner ? 2 : 3, height: box.height, step: step, font: font)
        let font = font(size), rows = Pen.wrap(text, font, spaced: spaced * size, width: box.width), top = box.midY - Double(rows.count) * size * step / 2
        for (i, row) in rows.enumerated() {
            pen.draw(Pen.line(row, font, colour(i == rows.count - 1), spaced: spaced * size), x: box.minX,
                     baseline: top + size * step * (Double(i) + 0.5) + font.capHeight / 2)
        }
        return (top, size)
    }

    /// The words on two strips at most. YouTube puts the length of the video at the bottom right, so they stay away from there.
    private func tape() {
        let text = words.uppercased(), step = 1.2, spaced = -0.02
        guard !text.isEmpty else { return }
        let size = Pen.fit(text, h * (isTall ? 0.07 : isBanner ? 0.2 : 0.165), spaced: spaced, width: w * (isTall ? 0.82 : isBanner ? 0.48 : 0.54), rows: 2,
                           height: h * 0.5, step: step, font: font)
        let font = font(size), rows = Pen.wrap(text, font, spaced: spaced * size, width: w * (isTall ? 0.82 : isBanner ? 0.48 : 0.54))
        let x = w * (isTall ? 0.07 : 0.045), top = isTall ? h * 0.1 : h * 0.93 - Double(rows.count) * size * step
        let lines = rows.map { Pen.line($0, font, Ink.void, spaced: spaced * size) }
        let strips = lines.enumerated().map { i, line in CGRect(x: x, y: top + Double(i) * size * step, width: Pen.width(line) + size * 0.5, height: size * step + 1) }
        // Your screen is often as white as the first strip, so their shadow keeps them apart.
        for strip in strips { pen.lifted(size * 0.35) { pen.fill(strip, Ink.void) } }
        for (i, strip) in strips.enumerated() {
            pen.fill(strip, i == strips.count - 1 ? accent : Self.pure)
            pen.draw(lines[i], x: x + size * 0.25, baseline: strip.minY + size * step / 2 + font.capHeight / 2)
        }
    }
}

extension Thumbnail.Face {
    /// The camera left out the top of your head.
    var isCutOff: Bool { head.minY < Double(photo.height) * 0.006 }
}

extension Pen {
    /// A whole picture in this place.
    func put(_ image: CGImage, in area: CGRect) {
        ctx.saveGState()
        ctx.translateBy(x: area.minX, y: area.maxY)
        ctx.scaleBy(x: 1, y: -1)
        ctx.draw(image, in: CGRect(origin: .zero, size: area.size))
        ctx.restoreGState()
    }

    /// Whatever is drawn inside stays in a shape with round corners.
    func inside(_ area: CGRect, radius: Double, _ body: () -> Void) {
        let r = max(0, min(radius, area.width / 2, area.height / 2))
        ctx.saveGState()
        ctx.addPath(CGPath(roundedRect: area, cornerWidth: r, cornerHeight: r, transform: nil))
        ctx.clip()
        body()
        ctx.restoreGState()
    }
}

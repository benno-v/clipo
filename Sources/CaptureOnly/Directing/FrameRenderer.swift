import AppKit
import CoreImage
import CoreText
import CoreVideo

/// Draws one frame of the finished video. The preview and the export both use this, so what you
/// watch is what you get. The recording's own files are only read.
final class FrameRenderer: @unchecked Sendable {
    /// What the tracks show at one moment. A picture that isn't there is simply left out.
    struct Pictures {
        var screen: CVPixelBuffer?
        var face: CVPixelBuffer?
        var clip: CVPixelBuffer?
        /// How a clip has to be turned. A phone that was held upright films on its side.
        var clipTurn = CGImagePropertyOrientation.up
    }

    /// How a film has to be turned to stand upright, from what its file says.
    static func turn(_ t: CGAffineTransform) -> CGImagePropertyOrientation {
        if t.b > 0.5, t.c < -0.5 { return .right }
        if t.b < -0.5, t.c > 0.5 { return .left }
        return t.a < -0.5 && t.d < -0.5 ? .down : .up
    }

    private let context = CIContext(options: [.workingColorSpace: NSNull(), .cacheIntermediates: false])
    private let mouse: MouseTrack
    private let mirror: Bool
    private let look: Look
    private let captions: Bool
    private let accent: CGColor

    init(mouse: MouseTrack, mirror: Bool, look: Look = Look(), captions: Bool = true) {
        self.mouse = mouse
        self.mirror = mirror
        self.look = look
        self.captions = captions
        accent = Ink.accent(look.accent)
    }

    /// The finished frame counts from the top left in its own points. Core Image counts from the
    /// bottom left, in pixels.
    private struct Easel {
        let size: CGSize
        let scale: Double
        var all: CGRect { CGRect(origin: .zero, size: size) }

        func pixels(_ area: CGRect) -> CGRect {
            CGRect(x: area.minX * scale, y: (size.height - area.maxY) * scale, width: area.width * scale, height: area.height * scale)
        }
    }

    func draw(_ timeline: CutTimeline, _ index: Int, at time: Double, _ pictures: Pictures, into output: CVPixelBuffer) {
        let shot = timeline.shots[index], format = timeline.format
        let easel = Easel(size: format.size, scale: Double(CVPixelBufferGetWidth(output)) / format.size.width)
        let t = shot.takeTime(at: time)
        let old = timeline.before(index), stage = timeline.stage(index, at: time), glide = timeline.glide(index, at: time)
        // A drawn picture that fills the frame comes up over the shot, and goes again before it ends.
        let cover = shot.graphic == nil || shot.isBeside ? 0 : min(1, (time - shot.start) / 0.25, max(0, shot.end - time) / 0.2)
        let open = timeline.opening(at: time)

        var picture = CIImage(color: CIColor(cgColor: Ink.void)).cropped(to: easel.pixels(easel.all))
        var window: CGRect?
        if !shot.clip.isEmpty {
            if let clip = pictures.clip { picture = Self.clip(CIImage(cvPixelBuffer: clip).oriented(pictures.clipTurn), easel).composited(over: picture) }
        } else if cover < 1, shot.showsScreen || old?.showsScreen == true, let screen = pictures.screen {
            let image = CIImage(cvPixelBuffer: screen), size = image.extent.size
            let view = Framing.view(for: shot, on: stage, format: format, screen: size, across: mouse.across, at: t)
            let whole = CGRect(origin: Framing.onFrame(.zero, view: view, pane: stage.pane, screen: size),
                               size: CGSize(width: size.width * stage.pane.width / view.width, height: size.height * stage.pane.width / view.width))
            if !whole.insetBy(dx: -1, dy: -1).contains(stage.pane) || stage.pane != easel.all {
                picture = Self.backdrop(image, easel).composited(over: picture)
            }
            picture = Self.put(image, at: whole, in: stage.pane, round: 16 * whole.width / max(stage.pane.width, 1), easel).composited(over: picture)
            window = whole
        }
        // Behind the first title the picture is dark and out of focus.
        if open > 0.002, window != nil || !shot.clip.isEmpty {
            let soft = picture.clampedToExtent().applyingGaussianBlur(sigma: 20 * open * easel.scale).cropped(to: easel.pixels(easel.all))
            picture = CIImage(color: CIColor(cgColor: Ink.void.at(0.66 * open))).cropped(to: easel.pixels(easel.all)).composited(over: soft)
        }
        if stage.shown > 0.002, cover < 1, let face = pictures.face {
            let push = old.map { Self.push($0, at: $0.end) + (Self.push(shot, at: time) - Self.push($0, at: $0.end)) * glide } ?? Self.push(shot, at: time)
            picture = faceLayer(CIImage(cvPixelBuffer: face), on: stage, push: push, over: picture, easel)
        }
        context.render(picture, to: output, bounds: easel.pixels(easel.all), colorSpace: nil)

        overlay(on: output, easel) { pen in
            if cover < 1, let window {
                pen.faded(1 - open) {
                    pen.within(stage.pane) {
                        // The pointer goes behind your small picture, not over it.
                        if stage.shown > 0.5 { pen.leaveOut(stage.face, radius: stage.round, of: easel.all) }
                        pen.outline(window, radius: 16 * window.width / max(stage.pane.width, 1), Ink.line, width: 1.5)
                        if shot.graphic == nil { drawMouse(pen, shot: shot, at: t, window: window, format: format) }
                    }
                }
            }
            if cover < 1, stage.shown > 0.5, stage.round > 1, pictures.face != nil { pen.outline(stage.face, radius: stage.round, Ink.line, width: 2) }
            if open > 0, shot.layout == .face, shot.showsFace { drawCard(pen, beside: stage.face, format: format, time) }
            if let graphic = shot.graphic {
                let shown = shot.isBeside ? min(1, (time - shot.start) / 0.25) : cover
                pen.faded(shown) {
                    pen.within(easel.all) {
                        if shot.isBeside { pen.leaveOut(stage.face, radius: stage.round, of: easel.all) }
                        GraphicPainter(pen: pen, accent: accent, format: format, beside: shot.isBeside, captions: captions)
                            .draw(graphic, elapsed: time - shot.start, length: shot.end - shot.start)
                    }
                }
            } else if shot.broll?.kind == .film, shot.clip.isEmpty {
                GraphicPainter(pen: pen, accent: accent, format: format).drawToFilm(shot.broll?.idea ?? "")
            }
            let signs = SignPainter(pen: pen, look: look, accent: accent, format: format)
            for sign in timeline.signs where time >= sign.start && time < sign.end {
                signs.draw(sign, elapsed: time - sign.start, left: sign.end - time, pane: Stage.of(timeline.shots[0], in: format).pane)
            }
            if captions, let now = Captions.current(shot.line.words, for: format, at: t) {
                drawCaption(pen, now.words, active: now.active, on: stage, format: format)
            }
        }
    }

    // MARK: - Pictures

    /// Puts a whole image at `spot`, which can reach past `area`, and shows what is inside `area`.
    private static func put(_ image: CIImage, at spot: CGRect, in area: CGRect, round: Double = 0, _ easel: Easel) -> CIImage {
        let target = easel.pixels(spot), source = image.extent
        guard source.width > 0, source.height > 0, target.width > 0, target.height > 0 else { return CIImage.empty() }
        let sx = target.width / source.width, sy = target.height / source.height
        let move = CGAffineTransform(a: sx, b: 0, c: 0, d: sy, tx: target.minX - source.minX * sx, ty: target.minY - source.minY * sy)
        var placed = image.transformed(by: move, highQualityDownsample: true)
        if round > 0.5, let mask = plate(spot, round: round, alpha: 1, easel) {
            placed = placed.applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: mask])
        }
        return placed.cropped(to: easel.pixels(area))
    }

    /// An even white shape with round corners, to cut pictures out with.
    private static func plate(_ area: CGRect, round: Double, alpha: Double, colour: CGColor = Ink.white, _ easel: Easel) -> CIImage? {
        let r = max(0, min(round, area.width / 2, area.height / 2)) * easel.scale
        return CIFilter(name: "CIRoundedRectangleGenerator", parameters: [
            "inputExtent": CIVector(cgRect: easel.pixels(area)), "inputRadius": r, "inputColor": CIColor(cgColor: colour.at(alpha)),
        ])?.outputImage
    }

    /// Where a whole image goes so that it fills an area of another shape without stretching.
    private static func filling(_ area: CGRect, _ image: CGSize, push: Double = 1) -> CGRect {
        let scale = max(area.width / max(image.width, 1), area.height / max(image.height, 1)) * push
        let w = image.width * scale, h = image.height * scale
        return CGRect(x: area.midX - w / 2, y: area.midY - h / 2, width: w, height: h)
    }

    /// A dark, blurred copy, so the space around a picture isn't empty.
    private static func backdrop(_ image: CIImage, _ easel: Easel) -> CIImage {
        put(image, at: filling(easel.all, image.extent.size), in: easel.all, easel)
            .clampedToExtent()
            .applyingGaussianBlur(sigma: 60 * easel.scale)
            .cropped(to: easel.pixels(easel.all))
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0.13, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 0.15, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0.19, w: 0),
            ])
    }

    /// Fills the frame with a clip, unless that would cut off too much of it.
    private static func clip(_ image: CIImage, _ easel: Easel) -> CIImage {
        let size = image.extent.size, frame = easel.size
        guard size.width > 0, size.height > 0 else { return CIImage.empty() }
        let across = frame.width / size.width, down = frame.height / size.height
        if min(across, down) / max(across, down) > 0.6 { return put(image, at: filling(easel.all, size), in: easel.all, easel) }
        let scale = min(across, down), w = size.width * scale, h = size.height * scale
        let spot = CGRect(x: (frame.width - w) / 2, y: (frame.height - h) / 2, width: w, height: h)
        return put(image, at: spot, in: easel.all, easel).composited(over: backdrop(image, easel))
    }

    /// A slow push in keeps your face alive, and it goes on for as long as you talk without a jump.
    /// After a jump you are a bit closer or further away, so it looks meant.
    private static func push(_ shot: RenderShot, at time: Double) -> Double {
        guard shot.layout == .face, shot.showsFace else { return 1 }
        return (shot.closer ? 1.13 : 1) + 0.04 * min(1, max(0, time - shot.run) / 8)
    }

    private func faceLayer(_ image: CIImage, on stage: Stage, push: Double, over picture: CIImage, _ easel: Easel) -> CIImage {
        var image = image
        if mirror { image = image.transformed(by: CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: image.extent.minX * 2 + image.extent.width, ty: 0)) }
        var face = Self.put(image, at: Self.filling(stage.face, image.extent.size, push: push), in: stage.face, easel)
        guard stage.round > 0.5 || stage.shown < 1 else { return face.composited(over: picture) }
        if let mask = Self.plate(stage.face, round: stage.round, alpha: stage.shown, easel) {
            face = face.applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: mask])
        }
        let shadow = Self.plate(stage.face.offsetBy(dx: 0, dy: 12), round: stage.round, alpha: 0.55 * stage.shown, colour: Ink.black, easel)?
            .applyingGaussianBlur(sigma: 24 * easel.scale).cropped(to: easel.pixels(easel.all))
        return face.composited(over: shadow.map { $0.composited(over: picture) } ?? picture)
    }

    // MARK: - Drawing on top

    /// Gives a pen for drawing over the finished picture, with (0, 0) at the top left.
    private func overlay(on buffer: CVPixelBuffer, _ easel: Easel, _ body: (Pen) -> Void) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer),
              let ctx = CGContext(data: base, width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer),
                                  bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return }
        ctx.scaleBy(x: easel.scale, y: easel.scale)
        ctx.translateBy(x: 0, y: easel.size.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        body(Pen(ctx: ctx))
    }

    /// The dark ground of the first title, next to your face or above it. Your picture fades into it.
    private func drawCard(_ pen: Pen, beside face: CGRect, format: VideoFormat, _ t: Double) {
        let all = CGRect(origin: .zero, size: format.size), wide = format == .wide
        let room = wide ? CGRect(x: 0, y: 0, width: face.minX, height: all.height) : CGRect(x: 0, y: 0, width: all.width, height: face.minY)
        pen.within(room) {
            pen.ground(all, light: wide ? 600 : 700, dial: wide ? CGPoint(x: 90, y: 1040) : CGPoint(x: 1010, y: 60), radius: wide ? 560 : 520,
                       bright: wide ? 0.18 : 0.5, accent, t)
        }
        let seam = min(wide ? 260 : 220, (wide ? face.minX : face.minY) * 0.5)
        guard seam > 1 else { return }
        if wide {
            pen.shade(Ink.void, from: CGPoint(x: face.minX, y: 0), to: CGPoint(x: face.minX + seam, y: 0), in: CGRect(x: face.minX, y: 0, width: seam, height: all.height))
        } else {
            pen.shade(Ink.void, from: CGPoint(x: 0, y: face.minY), to: CGPoint(x: 0, y: face.minY + seam), in: CGRect(x: 0, y: face.minY, width: all.width, height: seam))
        }
    }

    private func drawMouse(_ pen: Pen, shot: RenderShot, at t: Double, window: CGRect, format: VideoFormat) {
        func onFrame(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: window.minX + x * window.width, y: window.minY + y * window.height) }
        let big = format == .tall ? 2.6 : min(max(window.width / max(mouse.across, 1) * 1.2, 1.7), 2.6)
        for click in shot.line.clicks where t >= click.t && t < click.t + 0.55 {
            let p = (t - click.t) / 0.55, at = onFrame(click.x, click.y), r = (7 + 24 * Motion.out(p)) * big
            pen.dot(at, radius: r, accent.at(0.28 * (1 - p)))
            // A dark edge, so the ring also shows on a white page.
            pen.ring(at, radius: r + 1.5, Ink.black.at(0.3 * (1 - p)), width: 7)
            pen.ring(at, radius: r, accent.at(1 - p), width: 4)
        }
        guard let spot = mouse.position(at: t) else { return }
        let tip = onFrame(spot.x, spot.y)
        let outline: [(Double, Double)] = [(0, 0), (0, 17), (4, 13.2), (6.6, 19.4), (9.4, 18.2), (6.9, 12.2), (12.2, 12.2)]
        pen.pointer(outline.map { CGPoint(x: tip.x + $0.0 * big, y: tip.y + $0.1 * big) }, edge: 1.35 * big)
    }

    private func drawCaption(_ pen: Pen, _ words: [String], active: Int, on stage: Stage, format: VideoFormat) {
        let words = look.capitals ? words.map { $0.uppercased() } : words
        var size = (format == .wide ? 46.0 : 66) * look.size
        var font = Lettering.font(look.font, size: size)
        let edge = 0.55
        func widths() -> [Double] { words.map { Pen.width($0, font) } }
        func total(_ each: [Double]) -> Double { each.reduce(0, +) + 0.27 * size * Double(max(0, words.count - 1)) }
        let room = stage.captionWidth - edge * 2 * size
        var each = widths()
        if total(each) > room {
            size *= room / total(each)
            font = Lettering.font(look.font, size: size)
            each = widths()
        }
        let width = total(each), left = stage.caption.x - width / 2, y = stage.caption.y, baseline = y + font.capHeight / 2
        var places: [Double] = [], next = left
        for wide in each {
            places.append(next)
            next += wide + 0.27 * size
        }
        /// The word that gets a block of colour behind it.
        let block = look.captions == .block ? active : nil
        if look.captions == .plate {
            pen.fill(CGRect(x: left - edge * size, y: y - size * 0.8, width: width + edge * 2 * size, height: size * 1.6), radius: size * 0.24, Ink.void.at(0.84))
        } else {
            // Nothing is behind these words, so a dark edge keeps them readable on a white page.
            pen.lifted(size * 0.3) {
                for (i, word) in words.enumerated() where i != block { pen.draw(Pen.line(word, font, Ink.void, edge: 0.16), x: places[i], baseline: baseline) }
            }
        }
        for (i, word) in words.enumerated() {
            if i == block { pen.fill(CGRect(x: places[i] - size * 0.16, y: y - size * 0.62, width: each[i] + size * 0.32, height: size * 1.24), radius: size * 0.16, accent) }
            pen.draw(Pen.line(word, font, i == block ? Ink.void : (i == active ? accent : Ink.white)), x: places[i], baseline: baseline)
        }
    }
}

extension Pen {
    /// A shadow under what is drawn inside, so it can be read on any picture.
    func lifted(_ blur: Double, _ body: () -> Void) {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -blur * 0.25), blur: blur, color: Ink.black.at(0.9))
        ctx.setLineJoin(.round)
        body()
        ctx.restoreGState()
    }

    /// Whatever is drawn next stays out of a shape with round corners.
    func leaveOut(_ hole: CGRect, radius: Double, of area: CGRect) {
        let r = max(0, min(radius, hole.width / 2, hole.height / 2))
        ctx.addPath(CGPath(roundedRect: area, cornerWidth: 0, cornerHeight: 0, transform: nil))
        ctx.addPath(CGPath(roundedRect: hole, cornerWidth: r, cornerHeight: r, transform: nil))
        ctx.clip(using: .evenOdd)
    }

    /// The mouse pointer: black with a white edge.
    func pointer(_ outline: [CGPoint], edge: Double) {
        let path = CGMutablePath()
        path.addLines(between: outline)
        path.closeSubpath()
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 10, color: Ink.black.at(0.5))
        ctx.addPath(path)
        ctx.setFillColor(Ink.black)
        ctx.fillPath()
        ctx.restoreGState()
        ctx.addPath(path)
        ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        ctx.setLineWidth(edge)
        ctx.setLineJoin(.round)
        ctx.strokePath()
    }
}

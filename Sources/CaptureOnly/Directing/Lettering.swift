import AppKit
import CoreText

/// The fonts for the words in a video. They are all on this Mac already: none come with the app.
enum Lettering {
    struct Choice: Sendable, Equatable, Identifiable {
        var id: String
        var name: String
    }

    /// The Mac's own font, in each of its voices.
    static let own = [
        Choice(id: "system", name: "San Francisco"), Choice(id: "rounded", name: "San Francisco Rounded"),
        Choice(id: "expanded", name: "San Francisco Expanded"), Choice(id: "serif", name: "New York"), Choice(id: "mono", name: "SF Mono"),
    ]

    /// Fonts that come with a Mac and read well on a video. Any that this Mac doesn't have are left out.
    static let good = [
        "AvenirNext-Heavy", "HelveticaNeue-Bold", "DINAlternate-Bold", "DINCondensed-Bold", "Futura-Bold", "GillSans-Bold", "Charter-Black",
        "Georgia-Bold", "Rockwell-Bold", "AmericanTypewriter-Bold", "Menlo-Bold", "Arial-Black", "Impact", "Verdana-Bold", "TrebuchetMS-Bold",
        "ChalkboardSE-Bold", "MarkerFelt-Wide", "Noteworthy-Bold", "Copperplate-Bold",
    ]

    /// The font with this name. When this Mac doesn't have it, its own font takes over.
    static func font(_ id: String, size: CGFloat, weight: NSFont.Weight = .heavy) -> NSFont {
        let plain = NSFont.systemFont(ofSize: size, weight: weight)
        func voice(_ design: NSFontDescriptor.SystemDesign) -> NSFont {
            plain.fontDescriptor.withDesign(design).flatMap { NSFont(descriptor: $0, size: size) } ?? plain
        }
        switch id {
        case "system": return plain
        case "rounded": return voice(.rounded)
        case "serif": return voice(.serif)
        case "mono": return voice(.monospaced)
        case "expanded": return NSFont.systemFont(ofSize: size, weight: weight, width: .expanded)
        default: return NSFont(name: id, size: size) ?? plain
        }
    }

    /// What a font is called in a menu.
    static func name(of id: String) -> String {
        own.first { $0.id == id }?.name ?? NSFont(name: id, size: 12)?.displayName ?? own[0].name
    }

    /// The good ones that this Mac has.
    static var installed: [Choice] { good.filter { NSFont(name: $0, size: 12) != nil }.map { Choice(id: $0, name: name(of: $0)) } }

    /// Every font on this Mac that has letters in it: one for each family, as bold as it comes.
    @MainActor static let families: [Choice] = {
        let manager = NSFontManager.shared, odd = NSFontTraitMask([.italicFontMask, .nonStandardCharacterSetFontMask]).rawValue
        return manager.availableFontFamilies.filter { !$0.hasPrefix(".") }.compactMap { family in
            // Each member is its PostScript name, its style, its weight (5 is regular, 9 is bold) and its traits.
            let members = (manager.availableMembers(ofFontFamily: family) ?? []).compactMap { member -> (name: String, weight: Int)? in
                guard member.count > 3, let name = member[0] as? String, let weight = (member[2] as? NSNumber)?.intValue,
                      let traits = (member[3] as? NSNumber)?.uintValue, traits & odd == 0 else { return nil }
                return (name, weight)
            }
            return members.min { abs($0.weight - 9) < abs($1.weight - 9) }.map { Choice(id: $0.name, name: family) }
        }
    }()

    /// Narrow technical capitals and figures, for titles and numbers.
    static func instrument(size: CGFloat) -> NSFont {
        NSFont(name: "DINAlternate-Bold", size: size) ?? NSFont.systemFont(ofSize: size, weight: .bold)
    }
}

/// The colours of the finished video, apart from the accent that you pick.
enum Ink {
    static let void = colour(0.02, 0.027, 0.04)
    static let deck = colour(0.075, 0.09, 0.118)
    static let white = colour(0.94, 0.94, 0.98)
    static let soft = colour(0.64, 0.675, 0.73)
    static let black = colour(0, 0, 0)
    static let line = colour(0.94, 0.94, 0.98, 0.2)

    static func colour(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double = 1) -> CGColor {
        CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    static func accent(_ accent: Look.Accent) -> CGColor { colour(accent.rgb.0, accent.rgb.1, accent.rgb.2) }
}

extension CGColor {
    func at(_ alpha: Double) -> CGColor { copy(alpha: alpha) ?? self }
}

/// How things move: fast at first, then settling.
enum Motion {
    static func out(_ p: Double) -> Double { 1 - pow(1 - min(max(p, 0), 1), 4) }

    /// 0 to 1, starting `delay` seconds in.
    static func arrive(_ elapsed: Double, after delay: Double = 0, in length: Double = 0.55) -> Double { out((elapsed - delay) / length) }

    /// A little past the end and back, for things that land.
    static func land(_ elapsed: Double, after delay: Double = 0, in length: Double = 0.35) -> Double {
        let p = min(max((elapsed - delay) / length, 0), 1)
        return 1 + 2.2 * pow(p - 1, 3) + 1.2 * pow(p - 1, 2)
    }
}

/// Draws words and shapes on a finished frame. (0, 0) is at the top left.
struct Pen {
    let ctx: CGContext

    // MARK: Words

    /// With an `edge`, only the outline of the letters is drawn, that thick for a font of size 1.
    static func line(_ text: String, _ font: NSFont, _ colour: CGColor, spaced: Double = 0, edge: Double = 0) -> CTLine {
        var attributes: [NSAttributedString.Key: Any] = [.font: font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): colour]
        if spaced != 0 { attributes[.kern] = spaced }
        if edge != 0 { attributes[NSAttributedString.Key(kCTStrokeWidthAttributeName as String)] = edge * 100 }
        return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
    }

    static func width(_ line: CTLine) -> Double { CTLineGetTypographicBounds(line, nil, nil, nil) }

    static func width(_ text: String, _ font: NSFont, spaced: Double = 0) -> Double { width(line(text, font, Ink.white, spaced: spaced)) }

    func draw(_ line: CTLine, x: Double, baseline: Double) {
        ctx.textPosition = CGPoint(x: x, y: baseline)
        CTLineDraw(line, ctx)
    }

    /// Words that come up from behind an invisible edge under them.
    func rise(_ line: CTLine, x: Double, baseline: Double, size: Double, _ p: Double) {
        guard p > 0 else { return }
        if p >= 1 {
            draw(line, x: x, baseline: baseline)
            return
        }
        within(CGRect(x: x - size * 0.2, y: baseline - size * 1.1, width: Self.width(line) + size * 0.4, height: size * 1.42)) {
            draw(line, x: x, baseline: baseline + size * 1.35 * (1 - p))
        }
    }

    /// Rows of text that come up word by word.
    func rise(_ rows: [String], _ font: NSFont, size: Double, _ colour: CGColor, spaced: Double = 0, x: Double, top: Double, step: Double,
              _ elapsed: Double, each: Double = 0.05) {
        guard elapsed > 0 else { return }
        var count = 0.0
        for (i, row) in rows.enumerated() {
            let baseline = top + step * (Double(i) + 0.5) + font.capHeight / 2
            // Once they are all there, a row is one piece again.
            if elapsed > 0.6 + each * Double(row.split(separator: " ").count) + each * count {
                draw(Self.line(row, font, colour, spaced: spaced), x: x, baseline: baseline)
                count += Double(row.split(separator: " ").count)
                continue
            }
            var before = ""
            for word in row.split(separator: " ") {
                let left = before.isEmpty ? 0 : Self.width(before + " a", font, spaced: spaced) - Self.width("a", font, spaced: spaced)
                rise(Self.line(String(word), font, colour, spaced: spaced), x: x + left, baseline: baseline, size: size, Motion.arrive(elapsed, after: each * count))
                before += (before.isEmpty ? "" : " ") + word
                count += 1
            }
        }
    }

    /// The text on as many lines as it needs. They are about equally long, unless `even` is off.
    static func wrap(_ text: String, _ font: NSFont, spaced: Double = 0, width: Double, even: Bool = true) -> [String] {
        let space = Self.width("a a", font, spaced: spaced) - Self.width("aa", font, spaced: spaced)
        let words = text.split(separator: " ").map { (String($0), Self.width(String($0), font, spaced: spaced)) }
        func rows(_ limit: Double) -> [String] {
            var rows: [String] = []
            var used = 0.0
            for (word, wide) in words {
                if !rows.isEmpty, used + space + wide <= limit {
                    rows[rows.count - 1] += " " + word
                    used += space + wide
                } else {
                    rows.append(word)
                    used = wide
                }
            }
            return rows
        }
        var best = rows(width)
        guard even else { return best }
        for limit in stride(from: width - 20, through: width * 0.3, by: -20) {
            let tighter = rows(limit)
            if tighter.count > best.count { break }
            best = tighter
        }
        return best
    }

    /// A font size at which the text fits on this many lines, or fewer. The letters may shrink to
    /// this share of that size, when the text then needs fewer lines or leaves no word alone on one.
    static func fit(_ text: String, _ size: Double, spaced: Double = 0, width: Double, rows: Int, height: Double = .infinity, step: Double = 1.1,
                    shrink: Double = 1, font: (Double) -> NSFont) -> Double {
        var size = size, biggest = 0.0, best = (size: 0.0, lines: Double.infinity)
        while size > max(12, biggest * shrink) {
            let font = font(size), wrapped = wrap(text, font, spaced: spaced * size, width: width)
            let widths = wrapped.map { Self.width($0, font, spaced: spaced * size) }, widest = widths.max() ?? 0
            if wrapped.count <= rows, widest <= width, Double(wrapped.count) * size * step <= height {
                guard shrink < 1 else { return size }
                biggest = max(biggest, size)
                let lines = Double(wrapped.count) + ((widths.min() ?? 0) < widest * 0.4 ? 0.5 : 0)
                if lines < best.lines { best = (size, lines) }
            }
            size *= 0.96
        }
        return best.size > 0 ? best.size : size
    }

    /// With the curved apostrophe that belongs in big type.
    static func nice(_ text: String) -> String { text.replacingOccurrences(of: "'", with: "’") }

    // MARK: Shapes

    private static func path(_ rect: CGRect, _ radius: Double) -> CGPath {
        let r = max(0, min(radius, rect.width / 2, rect.height / 2))
        return CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
    }

    func fill(_ rect: CGRect, radius: Double = 0, _ colour: CGColor) {
        guard rect.width > 0, rect.height > 0 else { return }
        ctx.setFillColor(colour)
        if radius <= 0 {
            ctx.fill(rect)
        } else {
            ctx.addPath(Self.path(rect, radius))
            ctx.fillPath()
        }
    }

    func outline(_ rect: CGRect, radius: Double = 0, _ colour: CGColor, width: Double = 2) {
        guard rect.width > 0, rect.height > 0 else { return }
        ctx.setStrokeColor(colour)
        ctx.setLineWidth(width)
        ctx.addPath(Self.path(rect, radius))
        ctx.strokePath()
    }

    func dot(_ centre: CGPoint, radius: Double, _ colour: CGColor) {
        guard radius > 0 else { return }
        ctx.setFillColor(colour)
        ctx.fillEllipse(in: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
    }

    func ring(_ centre: CGPoint, radius: Double, _ colour: CGColor, width: Double = 2) {
        guard radius > 0 else { return }
        ctx.setStrokeColor(colour)
        ctx.setLineWidth(width)
        ctx.strokeEllipse(in: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
    }

    /// Straight lines from point to point.
    func stroke(_ points: [CGPoint], _ colour: CGColor, width: Double = 2, closed: Bool = false) {
        guard points.count > 1 else { return }
        let path = CGMutablePath()
        path.addLines(between: points)
        if closed { path.closeSubpath() }
        ctx.setStrokeColor(colour)
        ctx.setLineWidth(width)
        ctx.setLineJoin(.round)
        ctx.setLineCap(.round)
        ctx.addPath(path)
        ctx.strokePath()
    }

    /// Part of a circle, clockwise from the top. 1 is all the way round.
    func arc(_ centre: CGPoint, radius: Double, from: Double = 0, to: Double, _ colour: CGColor, width: Double) {
        guard to > from else { return }
        let steps = max(2, Int((to - from) * 120))
        let points = (0...steps).map { i -> CGPoint in
            let turn = from + (to - from) * Double(i) / Double(steps), angle = (turn * 2 - 0.5) * Double.pi
            return CGPoint(x: centre.x + radius * cos(angle), y: centre.y + radius * sin(angle))
        }
        stroke(points, colour, width: width)
    }

    /// A colour that is whole up to `start` and has faded away at `end`.
    func shade(_ colour: CGColor, from start: CGPoint, to end: CGPoint, in area: CGRect) {
        let steps = stride(from: 0.0, through: 1, by: 0.125).map { $0 }
        let colours = steps.map { colour.at(colour.alpha * (1 - Framing.ease($0))) }
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colours as CFArray, locations: steps.map { CGFloat($0) }) else { return }
        within(area) { ctx.drawLinearGradient(gradient, start: start, end: end, options: .drawsBeforeStartLocation) }
    }

    func glow(_ colour: CGColor, at centre: CGPoint, radius: Double, in area: CGRect) {
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [colour, colour.at(0)] as CFArray, locations: [0, 1]) else { return }
        within(area) { ctx.drawRadialGradient(gradient, startCenter: centre, startRadius: 0, endCenter: centre, endRadius: radius, options: []) }
    }

    /// The dark ground of titles and drawn pictures: some light from the top left, and a big faint
    /// dial that turns slowly.
    func ground(_ all: CGRect, light: Double, dial centre: CGPoint, radius: Double, bright turn: Double, _ accent: CGColor, _ t: Double) {
        fill(all, Ink.void)
        glow(Ink.colour(0.12, 0.16, 0.22, 0.75), at: CGPoint(x: all.width * 0.12, y: 0), radius: light, in: all)
        ring(centre, radius: radius, Ink.white.at(0.11), width: 2)
        ring(centre, radius: radius * 0.7, Ink.white.at(0.06), width: 2)
        for i in 0..<120 {
            let angle = Double(i) / 120 * 2 * .pi + t * 0.035, far = i % 10 == 0
            func at(_ r: Double) -> CGPoint { CGPoint(x: centre.x + r * cos(angle), y: centre.y + r * sin(angle)) }
            stroke([at(radius - 14), at(radius - (far ? 44 : 26))], Ink.white.at(far ? 0.2 : 0.1), width: 2)
        }
        arc(centre, radius: radius, from: turn + t * 0.006, to: turn + t * 0.006 + 0.06, accent.at(0.6), width: 5)
    }

    // MARK: Around other drawings

    func within(_ area: CGRect, _ body: () -> Void) {
        ctx.saveGState()
        ctx.clip(to: area)
        body()
        ctx.restoreGState()
    }

    /// Everything drawn inside fades as one.
    func faded(_ alpha: Double, _ body: () -> Void) {
        guard alpha > 0.002 else { return }
        guard alpha < 0.998 else { return body() }
        ctx.saveGState()
        ctx.setAlpha(alpha)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        body()
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }

    /// Bigger or smaller around a point.
    func scaled(_ scale: Double, around centre: CGPoint, _ body: () -> Void) {
        guard scale > 0.001 else { return }
        ctx.saveGState()
        ctx.translateBy(x: centre.x, y: centre.y)
        ctx.scaleBy(x: scale, y: scale)
        ctx.translateBy(x: -centre.x, y: -centre.y)
        body()
        ctx.restoreGState()
    }
}

import AppKit
import CoreText

/// Draws the titles, the names of the parts and your own name, in the style you picked.
struct SignPainter {
    let pen: Pen
    let look: Look
    let accent: CGColor
    let format: VideoFormat

    private var tall: Bool { format == .tall }
    /// Words start here.
    private var left: Double { tall ? 72 : 96 }

    /// `pane` is where the screen is seen when the video starts.
    func draw(_ sign: Sign, elapsed t: Double, left remaining: Double, pane: CGRect) {
        // Everything goes a little quicker than it came. The first title is gone before the picture
        // takes its place back.
        let out = 1 - Framing.ease((0.3 - remaining + (sign.kind == .opening ? 0.4 : 0)) / 0.3)
        pen.faded(out) {
            switch sign.kind {
            case .opening: opening(sign, t, in: room(sign, pane: pane))
            case .title: plate(sign.text, number: nil, sign, t)
            case .chapter(let number): plate(sign.text, number: number, sign, t)
            case .name: name(sign, t)
            }
        }
    }

    // MARK: Fonts

    /// Orbit is set in spaced capitals, Punch in heavy type and Quiet in the Mac's normal type.
    private func font(_ size: Double) -> NSFont {
        if look.titlesMatch { return Lettering.font(look.font, size: size) }
        return switch look.titles {
        case .orbit: Lettering.instrument(size: size)
        case .punch: .systemFont(ofSize: size, weight: .black)
        case .quiet: .systemFont(ofSize: size, weight: .semibold)
        }
    }

    private var spaced: Double { look.titles == .orbit ? 0.07 : 0 }

    private func written(_ text: String) -> String { look.titles == .quiet ? Pen.nice(text) : Pen.nice(text).uppercased() }

    /// The words on a few rows that fit, and their font. A phone needs the letters big.
    private func rows(_ text: String, _ size: Double, width: Double, most: Int, height: Double = .infinity, step: Double = 1.1)
        -> (rows: [String], font: NSFont, size: Double) {
        let size = Pen.fit(text, size, spaced: spaced, width: width, rows: most, height: height, step: step, shrink: most == 1 ? 1 : (tall ? 0.85 : 0.68), font: font)
        return (Pen.wrap(text, font(size), spaced: spaced * size, width: width), font(size), size)
    }

    // MARK: Styles

    /// Next to your face, or over the darkened screen.
    private func room(_ sign: Sign, pane: CGRect) -> CGRect {
        if sign.low { return tall ? CGRect(x: left, y: 150, width: 936, height: 480) : CGRect(x: left, y: 130, width: 790, height: 740) }
        return tall ? CGRect(x: left, y: pane.midY - 300, width: 936, height: 600) : CGRect(x: left, y: 130, width: min(1300, pane.width - left - 60), height: 740)
    }

    /// The title that a video opens with.
    private func opening(_ sign: Sign, _ t: Double, in room: CGRect) {
        let punch = look.titles == .punch, step = punch ? 1.2 : 1.12
        let set = rows(written(sign.text), tall ? (punch ? 124 : 116) : (punch ? 150 : 136), width: room.width - (punch ? 60 : 0), most: 5,
                       height: room.height - (look.titles == .orbit ? 60 : 0), step: step)
        let high = set.size * step, top = room.midY - high * Double(set.rows.count) / 2
        switch look.titles {
        case .punch:
            tape(set.rows, set.font, set.size, x: left, top: top, step: high, t)
        case .orbit:
            pen.rise(set.rows, set.font, size: set.size, Ink.white, spaced: spaced * set.size, x: left, top: top + 26, step: high, t - 0.1, each: 0.07)
            scale(x: left, y: top - set.size * 0.2, width: room.width, t)
        case .quiet:
            pen.rise(set.rows, set.font, size: set.size, Ink.white, x: left, top: top, step: high, t - 0.05, each: 0.04)
        }
    }

    /// Words on a dark plate that opens from its left edge.
    private func plate(_ text: String, number: Int?, _ sign: Sign, _ t: Double) {
        let text = written(text), size = tall ? 56.0 : 50, high = size * 1.9
        let y = sign.place(in: format).minY
        let set = rows(text, size, width: (tall ? 936 : 1100) - high * (number == nil ? 0.8 : 1.6), most: 1)
        let line = Pen.line(set.rows.first ?? "", set.font, Ink.white, spaced: spaced * set.size), wide = Pen.width(line)
        let figure = number.map { Pen.line("\($0)", Lettering.instrument(size: size * 1.12), look.titles == .punch ? Ink.void : accent) }
        let figureWidth = figure.map { Pen.width($0) + high * 0.62 } ?? 0
        let baseline = y + high / 2 + set.font.capHeight / 2, big = y + high / 2 + Lettering.instrument(size: size * 1.12).capHeight / 2

        switch look.titles {
        case .punch:
            // The number and the words are two pieces of tape, one after the other.
            if let figure {
                let p = Motion.arrive(t, in: 0.3)
                pen.fill(CGRect(x: left, y: y, width: figureWidth * p, height: high), accent)
                pen.within(CGRect(x: left, y: y, width: figureWidth * p, height: high)) { pen.draw(figure, x: left + high * 0.31, baseline: big) }
            }
            let p = Motion.arrive(t, after: number == nil ? 0 : 0.12, in: 0.35), x = left + figureWidth
            let space = CGRect(x: x, y: y, width: (wide + high * 0.76) * p, height: high)
            pen.fill(space, number == nil ? accent : Ink.white)
            pen.within(space) { pen.draw(Pen.line(set.rows.first ?? "", set.font, Ink.void), x: x + high * 0.38, baseline: baseline) }
        case .orbit:
            let bar = Motion.arrive(t, in: 0.3), p = Motion.arrive(t, after: 0.1, in: 0.5)
            let whole = figureWidth + wide + high * 0.8
            pen.fill(CGRect(x: left + 6, y: y, width: whole * p, height: high), Ink.void.at(0.93))
            pen.fill(CGRect(x: left + 6, y: y + high - 2, width: whole * p, height: 2), Ink.white.at(0.22))
            pen.fill(CGRect(x: left, y: y + high / 2 * (1 - bar), width: 6, height: high * bar), accent)
            pen.within(CGRect(x: left, y: y, width: 6 + whole * p, height: high)) {
                var x = left + 6 + high * 0.36
                if let figure {
                    pen.draw(figure, x: x, baseline: big)
                    x += figureWidth
                    pen.fill(CGRect(x: x - high * 0.33, y: y + high * 0.26, width: 2, height: high * 0.48), Ink.white.at(0.3))
                }
                pen.rise(line, x: x, baseline: baseline, size: set.size, Motion.arrive(t, after: 0.2))
            }
        case .quiet:
            let p = Motion.arrive(t, in: 0.5), whole = figureWidth + wide + high * 0.7
            pen.faded(p) {
                pen.fill(CGRect(x: left, y: y + 14 * (1 - p), width: whole, height: high), radius: high / 2, Ink.void.at(0.9))
                var x = left + high * 0.35
                if let figure {
                    pen.draw(figure, x: x, baseline: big + 14 * (1 - p))
                    x += figureWidth - high * 0.24
                }
                pen.draw(line, x: x, baseline: baseline + 14 * (1 - p))
            }
        }
    }

    /// Who is talking: your name, and what you do.
    private func name(_ sign: Sign, _ t: Double) {
        let size = tall ? 60.0 : 58, small = size * 0.56, x = left + (look.titles == .orbit ? 34 : 0)
        let set = rows(written(sign.text), size, width: tall ? 860 : 1000, most: 1)
        let role = NSFont.systemFont(ofSize: small, weight: .medium), roleLine = Pen.line(sign.small, role, look.titles == .punch ? Ink.void : Ink.white)
        let hasRole = !sign.small.isEmpty, bottom = tall ? 1370.0 : 868
        let high = size * 1.5 + (hasRole ? small * 1.9 : 0), top = bottom - high
        let nameLine = Pen.line(set.rows.first ?? "", set.font, look.titles == .punch ? Ink.void : Ink.white, spaced: spaced * set.size)
        let wide = max(Pen.width(nameLine), hasRole ? Pen.width(roleLine) : 0)
        let first = top + size * 0.75 + set.font.capHeight / 2, second = top + size * 1.5 + small * 0.95 + role.capHeight / 2

        switch look.titles {
        case .punch:
            let p = Motion.arrive(t, in: 0.35), q = Motion.arrive(t, after: 0.14, in: 0.35), edge = size * 0.4
            let a = CGRect(x: x, y: top, width: (Pen.width(nameLine) + edge * 2) * p, height: size * 1.5)
            pen.fill(a, Ink.white)
            pen.within(a) { pen.draw(nameLine, x: x + edge, baseline: first) }
            guard hasRole else { return }
            let b = CGRect(x: x, y: top + size * 1.5, width: (Pen.width(roleLine) + edge * 2) * q, height: small * 1.9)
            pen.fill(b, accent)
            pen.within(b) { pen.draw(roleLine, x: x + edge, baseline: second) }
        case .orbit:
            let bar = Motion.arrive(t, in: 0.4), p = Motion.arrive(t, after: 0.1, in: 0.5), whole = wide + 68
            let space = CGRect(x: left + 6, y: top, width: whole * p, height: high + 6)
            pen.fill(space, Ink.void.at(0.93))
            pen.fill(CGRect(x: left, y: top + (high + 6) * (1 - bar), width: 6, height: (high + 6) * bar), accent)
            pen.within(space) {
                pen.rise(nameLine, x: x, baseline: first, size: set.size, Motion.arrive(t, after: 0.2))
                guard hasRole else { return }
                pen.fill(CGRect(x: x, y: top + size * 1.48, width: wide * Motion.arrive(t, after: 0.3, in: 0.7), height: 2), Ink.white.at(0.3))
                pen.rise(roleLine, x: x, baseline: second + 2, size: small, Motion.arrive(t, after: 0.35))
            }
        case .quiet:
            let p = Motion.arrive(t, in: 0.6), up = 14 * (1 - p)
            pen.faded(p) {
                pen.fill(CGRect(x: x, y: top - 6 + up, width: wide + 72, height: high + 14), radius: 26, Ink.void.at(0.9))
                pen.draw(nameLine, x: x + 36, baseline: first + up)
                if hasRole { pen.draw(roleLine, x: x + 36, baseline: second - 4 + up) }
            }
        }
    }

    // MARK: Pieces

    /// Each row on its own piece of tape, and the last one in your colour.
    private func tape(_ rows: [String], _ font: NSFont, _ size: Double, x: Double, top: Double, step: Double, _ t: Double) {
        for (i, row) in rows.enumerated() {
            let p = Motion.arrive(t, after: 0.05 + Double(i) * 0.12, in: 0.35), wide = Pen.width(row, font) + size * 0.5
            let piece = CGRect(x: x, y: top + step * Double(i), width: wide * p, height: step + 0.5)
            pen.fill(piece, i == rows.count - 1 ? accent : Ink.white)
            pen.within(piece) {
                pen.rise(Pen.line(row, font, Ink.void), x: x + size * 0.25, baseline: piece.midY + font.capHeight / 2, size: size,
                         Motion.arrive(t, after: 0.12 + Double(i) * 0.12, in: 0.4))
            }
        }
    }

    /// A thin measuring line with a bright start.
    private func scale(x: Double, y: Double, width: Double, _ t: Double) {
        let p = Motion.arrive(t, after: 0.05, in: 0.9)
        pen.fill(CGRect(x: x, y: y - 1, width: width * p, height: 2), Ink.white.at(0.4))
        for i in 0...40 where Double(i) / 40 <= p {
            pen.fill(CGRect(x: x + width * Double(i) / 40 - 1, y: y - (i % 10 == 0 ? 16 : 8), width: 2, height: i % 10 == 0 ? 16 : 8), Ink.white.at(0.4))
        }
        pen.fill(CGRect(x: x, y: y - 3, width: 130 * min(1, p * 1.5), height: 6), accent)
    }
}

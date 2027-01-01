import AppKit
import CoreText

/// A number with something around it, such as "3 hours" or "$1,200", so that it can count up.
struct Figure: Sendable, Equatable {
    var before = ""
    var value = 0.0
    var after = ""
    private var decimals = 0
    private var point = "."
    private var comma = ""

    /// nil when there is no number in the text.
    init?(_ text: String) {
        guard let place = text.range(of: "[0-9]{1,3}([ \u{00A0}][0-9]{3})+(?![0-9])|[0-9]+([.,][0-9]+)*", options: .regularExpression) else { return nil }
        let written = String(text[place])
        let marks = written.filter { !$0.isNumber }, parts = written.split(whereSeparator: { !$0.isNumber })
        before = text[..<place.lowerBound].trimmingCharacters(in: .whitespaces)
        after = text[place.upperBound...].trimmingCharacters(in: .whitespaces)
        // "1,200", "1 200" and "1.200.000" are thousands, "3.5" and "1,25" are not.
        let isGrouped = !marks.isEmpty && Set(marks).count == 1 && parts.dropFirst().allSatisfy { $0.count == 3 }
        if isGrouped {
            comma = String(marks.prefix(1))
        } else if let last = marks.last {
            point = String(last)
            comma = String(marks.dropLast().prefix(1))
            decimals = parts.last?.count ?? 0
        }
        let whole = isGrouped ? parts.joined() : parts.dropLast(marks.isEmpty ? 0 : 1).joined()
        guard whole.count <= 12, decimals <= 4, let value = Double(marks.isEmpty || isGrouped ? whole : whole + "." + (parts.last ?? "0")) else { return nil }
        self.value = value
    }

    /// How it reads while it counts up, from 0 to 1.
    func text(at p: Double) -> String {
        let written = String(format: "%.\(decimals)f", value * min(max(p, 0), 1))
        let parts = written.split(separator: ".")
        var whole = String(parts.first ?? "0")
        if !comma.isEmpty {
            var at = whole.count - 3
            while at > 0 {
                whole.insert(contentsOf: comma, at: whole.index(whole.startIndex, offsetBy: at))
                at -= 3
            }
        }
        return parts.count > 1 ? whole + point + parts[1] : whole
    }
}

/// Draws b-roll: big type, thin lines and figures, like the screens of a spacecraft.
struct GraphicPainter {
    let pen: Pen
    let accent: CGColor
    let format: VideoFormat
    /// Next to your face, in the screen's place, instead of over the whole picture.
    var beside = false
    /// There has to be room for captions below.
    var captions = true

    private var all: CGRect { CGRect(origin: .zero, size: format.size) }

    /// Where everything goes. The rest stays empty.
    private var box: CGRect {
        let room = switch (format, beside) {
        case (.tall, false): CGRect(x: 96, y: 310, width: 888, height: 960)
        case (.tall, true): CGRect(x: 96, y: 160, width: 888, height: 860)
        case (.wide, false): CGRect(x: 170, y: 110, width: 1580, height: 770)
        case (.wide, true): CGRect(x: 104, y: 120, width: 1040, height: 760)
        }
        return captions ? room : room.offsetBy(dx: 0, dy: format == .tall && !beside ? 130 : 40)
    }

    func draw(_ item: Broll, elapsed t: Double, length: Double) {
        ground(t)
        let heading = item.title.isEmpty ? item.idea : item.title
        // It keeps moving a little for as long as it is there.
        pen.scaled(1 + 0.025 * min(1, t / max(length, 1)), around: CGPoint(x: box.minX, y: box.midY)) {
            guard item.art != .words, let last = item.items.last else { return words(heading, t) }
            let others = Array(item.items.dropLast())
            switch item.art {
            case .number:
                if let figure = Figure(last) { number(figure, heading, t) } else { words(last, t) }
            case .typing: typing(last, heading, t, length)
            case .before where !others.isEmpty: before(others, last, heading, t, length)
            case .gather where !others.isEmpty: gather(others, last, heading, t, length)
            case .flow where !others.isEmpty: flow(item.items, heading, t, length)
            default: list(item.items, heading, t, length)
            }
        }
    }

    /// The dial is half out of the picture, and its bright part stays clear of the words.
    private func ground(_ t: Double) {
        let pane = beside && format == .wide ? 1236.0 : all.width, whole = format == .tall && !beside
        let centre = CGPoint(x: pane * 0.94, y: all.height * (format == .tall ? (beside ? 0.5 : 0.8) : 0.98))
        let long = max(all.width, all.height)
        pen.ground(all, light: long * 0.75, dial: centre, radius: long * (beside ? 0.3 : 0.36), bright: whole ? -0.35 : -0.04, accent, t)
    }

    // MARK: Text

    /// Rows of text of one size.
    private struct Block {
        var rows: [String]
        var font: NSFont
        var size: Double
        var step: Double
        var height: Double { step * Double(rows.count) }
    }

    private func block(_ text: String, _ size: Double, width: Double, rows: Int, step: Double = 1.1, weight: NSFont.Weight = .heavy, shrink: Double = 1) -> Block {
        func font(_ size: Double) -> NSFont { .systemFont(ofSize: size, weight: weight) }
        let text = Pen.nice(text), size = Pen.fit(text, size, width: width, rows: rows, shrink: shrink, font: font)
        return Block(rows: Pen.wrap(text, font(size), width: width), font: font(size), size: size, step: size * step)
    }

    /// Words come up one after the other.
    private func rise(_ block: Block, _ colour: CGColor, x: Double, top: Double, _ t: Double, after delay: Double = 0, each: Double = 0.05) {
        pen.rise(block.rows, block.font, size: block.size, colour, x: x, top: top, step: block.step, t - delay, each: each)
    }

    private func headline(_ text: String) -> Block {
        block(text, format == .tall ? (beside ? 70 : 84) : (beside ? 64 : 76), width: box.width, rows: 2, shrink: 0.8)
    }

    /// When the nth of `count` things comes. They spread out over what you say, but not too far.
    private func when(_ i: Int, of count: Int, _ length: Double) -> Double {
        0.35 + Double(i) * min(1.1, max(0.22, (length * 0.72 - 0.4) / Double(max(count, 1))))
    }

    /// A thin line that grows from the left, with a bright start.
    private func rule(_ x: Double, _ y: Double, width: Double, bright: Double = 0, _ p: Double) {
        pen.fill(CGRect(x: x, y: y - 1, width: width * p, height: 2), Ink.white.at(0.2))
        if bright > 0 { pen.fill(CGRect(x: x, y: y - 3, width: min(bright, width) * min(1, p * 1.6), height: 6), accent) }
    }

    // MARK: Pictures

    private func words(_ text: String, _ t: Double) {
        let big = block(text, format == .tall ? (beside ? 132 : 156) : (beside ? 124 : 176), width: box.width, rows: 4, step: 1.04, shrink: format == .tall ? 0.85 : 0.68)
        let gap = big.size * 0.42, top = box.midY - (big.height + gap) / 2
        rise(big, Ink.white, x: box.minX, top: top, t, after: 0.12, each: 0.09)
        rule(box.minX, top + big.height + gap, width: box.width, bright: 150, Motion.arrive(t, after: 0.3, in: 0.9))
    }

    private func list(_ items: [String], _ heading: String, _ t: Double, _ length: Double) {
        let head = headline(heading), gap = head.size * 0.55
        let row = min(format == .tall ? 158 : 134, (box.height - head.height - gap) / Double(items.count))
        var y = box.midY - (head.height + gap + row * Double(items.count)) / 2
        rise(head, Ink.white, x: box.minX, top: y, t)
        y += head.height + gap
        for (i, text) in items.enumerated() {
            let since = t - when(i, of: items.count, length)
            rule(box.minX, y, width: box.width, Motion.arrive(t, after: 0.15 + Double(i) * 0.06, in: 0.8))
            pen.faded(Motion.arrive(since, in: 0.3)) {
                let font = Lettering.instrument(size: row * 0.46)
                pen.draw(Pen.line("\(i + 1)", font, accent), x: box.minX + 4, baseline: y + row / 2 + font.capHeight / 2)
            }
            let line = block(text, row * 0.44, width: box.width - row * 0.72, rows: 1, weight: .semibold)
            rise(line, Ink.white, x: box.minX + row * 0.72, top: y + (row - line.step) / 2, since)
            y += row
        }
        rule(box.minX, y, width: box.width, Motion.arrive(t, after: 0.4, in: 0.8))
    }

    /// Where it all leads: outlined in your colour.
    private func result(_ text: String, in place: CGRect, _ since: Double) {
        let p = Motion.arrive(since, in: 0.6)
        guard p > 0 else { return }
        pen.glow(accent.at(0.22 * p), at: CGPoint(x: place.midX, y: place.midY), radius: place.width * 0.6, in: all)
        let open = CGRect(x: place.minX, y: place.minY, width: max(place.width * p, 24), height: place.height)
        pen.fill(open, radius: 14, Ink.deck)
        pen.fill(open, radius: 14, accent.at(0.14))
        pen.outline(open.insetBy(dx: 2, dy: 2), radius: 13, accent, width: 4)
        let inside = place.width - place.height * 0.6
        let line = block(text, place.height * 0.42, width: inside, rows: place.height > 220 ? 2 : 1)
        rise(line, Ink.white, x: place.minX + place.height * 0.3, top: place.midY - line.height / 2, since, after: 0.18)
    }

    private func before(_ old: [String], _ new: String, _ heading: String, _ t: Double, _ length: Double) {
        let head = headline(heading), gap = head.size * 0.5, end = format == .tall ? 190.0 : 170
        let row = min(format == .tall ? 132 : 116, (box.height - head.height - gap * 2 - end) / Double(old.count))
        var y = box.midY - (head.height + gap * 2 + row * Double(old.count) + end) / 2
        rise(head, Ink.white, x: box.minX, top: y, t)
        y += head.height + gap
        for (i, text) in old.enumerated() {
            let since = t - when(i, of: old.count + 1, length)
            let line = block(text, row * 0.5, width: box.width, rows: 1, weight: .semibold)
            let struck = Motion.arrive(since, after: 0.4, in: 0.45), width = Pen.width(line.rows[0], line.font)
            pen.faded(1 - 0.5 * struck) { rise(line, Ink.white, x: box.minX, top: y + (row - line.step) / 2, since) }
            pen.fill(CGRect(x: box.minX - 10, y: y + row / 2 - 3, width: (width + 20) * struck, height: 6), Ink.colour(1, 0.4, 0.36))
            y += row
        }
        result(new, in: CGRect(x: box.minX, y: y + gap, width: box.width, height: end), t - when(old.count, of: old.count + 1, length) - 0.35)
    }

    /// The things run together along one line into what they make.
    private func gather(_ parts: [String], _ whole: String, _ heading: String, _ t: Double, _ length: Double) {
        let head = headline(heading), gap = head.size * 0.6, count = Double(parts.count)
        let done = when(parts.count, of: parts.count + 1, length)
        let side = format == .wide && !beside
        let cell = min(format == .tall ? 132 : 116, (box.height - head.height - gap * (side ? 1 : 2.2) - (side ? 0 : 190) - 22 * (count - 1)) / count)
        let cells = cell * count + 22 * (count - 1)
        let below = side ? 0.0 : gap * 1.2 + 190
        var y = box.midY - (head.height + gap + cells + below) / 2
        rise(head, Ink.white, x: box.minX, top: y, t)
        y += head.height + gap

        let wide = side ? box.width * 0.42 : box.width - 74
        let bus = box.minX + wide + (side ? 90 : 60)
        let place = side ? CGRect(x: bus + 90, y: y + cells / 2 - 125, width: box.maxX - bus - 90, height: 250)
            : CGRect(x: box.minX, y: y + cells + gap * 1.2, width: box.width, height: 190)
        let joined = Motion.arrive(t, after: done - 0.25, in: 0.6)
        for (i, text) in parts.enumerated() {
            let since = t - when(i, of: parts.count + 1, length), p = Motion.arrive(since, in: 0.5)
            let spot = CGRect(x: box.minX, y: y + Double(i) * (cell + 22), width: wide, height: cell)
            pen.faded(p) {
                let now = spot.offsetBy(dx: -40 * (1 - p), dy: 0)
                pen.fill(now, radius: 12, Ink.deck)
                pen.outline(now.insetBy(dx: 1, dy: 1), radius: 11, Ink.white.at(0.24), width: 2)
                let line = block(text, cell * 0.4, width: wide - cell * 0.6, rows: 1, weight: .semibold)
                pen.draw(Pen.line(line.rows[0], line.font, Ink.white), x: now.minX + cell * 0.3, baseline: now.midY + line.font.capHeight / 2)
                pen.dot(CGPoint(x: now.maxX, y: now.midY), radius: 7, accent)
            }
            guard joined > 0 else { continue }
            // Out of the thing, along the shared line, and into what they make.
            let turn = side ? place.midY : place.minY
            let path = [CGPoint(x: spot.maxX, y: spot.midY), CGPoint(x: bus, y: spot.midY), CGPoint(x: bus, y: turn)] + (side ? [CGPoint(x: place.minX, y: turn)] : [])
            pen.stroke(Self.part(of: path, joined), accent.at(0.9), width: 4)
        }
        result(whole, in: place, t - done - 0.15)
    }

    /// The first share of a line of points.
    private static func part(of path: [CGPoint], _ p: Double) -> [CGPoint] {
        let legs = zip(path, path.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
        var left = legs.reduce(0, +) * p
        var points = path.prefix(1).map { $0 }
        for (i, leg) in legs.enumerated() where left > 0 && leg > 0 {
            let share = min(1, left / leg)
            points.append(CGPoint(x: path[i].x + (path[i + 1].x - path[i].x) * share, y: path[i].y + (path[i + 1].y - path[i].y) * share))
            left -= leg
        }
        return points
    }

    private func number(_ figure: Figure, _ heading: String, _ t: Double) {
        let name = block(heading, format == .tall ? (beside ? 56 : 68) : (beside ? 54 : 62), width: box.width * 0.86, rows: 2, weight: .bold)
        let radius = min(box.width, box.height - name.height * 0.7) / 2 - 10
        let centre = CGPoint(x: format == .wide && !beside ? box.midX : box.midX, y: box.minY + radius + (box.height - radius * 1.8 - name.height) / 2)
        let p = Motion.arrive(t, after: 0.15, in: 1.5)
        pen.arc(centre, radius: radius, from: -0.375, to: 0.375, Ink.white.at(0.16), width: 4)
        pen.arc(centre, radius: radius, from: -0.375, to: -0.375 + 0.75 * p, accent, width: 12)
        for i in 0...60 {
            let share = Double(i) / 60, angle = (-0.375 + 0.75 * share) * 2 * .pi - .pi / 2, far = i % 10 == 0
            func at(_ r: Double) -> CGPoint { CGPoint(x: centre.x + r * cos(angle), y: centre.y + r * sin(angle)) }
            pen.stroke([at(radius - 24), at(radius - (far ? 54 : 38))], Ink.white.at(share <= p ? 0.75 : 0.18), width: 3)
        }

        // The figure keeps its place while it counts, so it doesn't shiver.
        let full = figure.text(at: 1), room = radius * 1.44
        let small = figure.before + (figure.after.count <= 2 ? figure.after : "")
        var size = radius * 0.86
        func width(_ size: Double) -> Double {
            Pen.width(full, Lettering.instrument(size: size)) + (small.isEmpty ? 0 : Pen.width(small, Lettering.instrument(size: size * 0.5)) + size * 0.08)
        }
        while width(size) > room { size *= 0.95 }
        let font = Lettering.instrument(size: size), half = Lettering.instrument(size: size * 0.5)
        let under = figure.after.count > 2 ? figure.after : ""
        let baseline = centre.y + font.capHeight / 2 - (under.isEmpty ? 0 : radius * 0.12)
        var x = centre.x - width(size) / 2
        pen.faded(Motion.arrive(t, after: 0.05, in: 0.3)) {
            if !figure.before.isEmpty {
                pen.draw(Pen.line(figure.before, half, accent), x: x, baseline: baseline)
                x += Pen.width(figure.before, half) + size * 0.08
            }
            let now = figure.text(at: p), wide = Pen.width(full, font)
            pen.draw(Pen.line(now, font, Ink.white), x: x + wide - Pen.width(now, font), baseline: baseline)
            x += wide + size * 0.08
            if !figure.after.isEmpty, under.isEmpty { pen.draw(Pen.line(figure.after, half, accent), x: x, baseline: baseline) }
            if !under.isEmpty {
                let unit = block(under, radius * 0.24, width: radius * 1.3, rows: 1, weight: .semibold)
                pen.draw(Pen.line(unit.rows[0], unit.font, accent), x: centre.x - Pen.width(unit.rows[0], unit.font) / 2, baseline: baseline + radius * 0.4)
            }
        }
        let top = centre.y + radius * 0.8
        for (i, row) in name.rows.enumerated() {
            pen.rise(Pen.line(row, name.font, Ink.white), x: centre.x - Pen.width(row, name.font) / 2, baseline: top + name.step * (Double(i) + 0.5) + name.font.capHeight / 2,
                     size: name.size, Motion.arrive(t, after: 0.5 + Double(i) * 0.1))
        }
    }

    private func flow(_ steps: [String], _ heading: String, _ t: Double, _ length: Double) {
        let head = headline(heading), gap = head.size * 0.8, count = steps.count, big = beside ? 26.0 : 30
        func lit(_ i: Int) -> Double { t - when(i, of: count, length) }
        func node(_ at: CGPoint, _ i: Int) {
            let since = lit(i), p = Motion.arrive(since, in: 0.4)
            pen.dot(at, radius: big + 2, Ink.void)
            pen.ring(at, radius: big, Ink.white.at(0.35), width: 3)
            pen.dot(at, radius: big * Motion.land(since), accent)
            // A ring runs off when a step is reached.
            if since > 0, since < 0.7 { pen.ring(at, radius: big + 46 * Motion.out(since / 0.7), accent.at(0.8 * (1 - since / 0.7)), width: 4) }
            let number = Lettering.instrument(size: big * 1.25)
            pen.draw(Pen.line("\(i + 1)", number, p > 0.5 ? Ink.void : Ink.white.at(0.7)), x: at.x - Pen.width("\(i + 1)", number) / 2, baseline: at.y + number.capHeight / 2)
        }
        /// How far the bright line has come between the first step and the last.
        let reached = (1..<count).reduce(0.0) { $0 + Framing.ease((lit($1) + 0.4) / 0.4) } / Double(count - 1)

        if format == .wide, !beside {
            let column = box.width / Double(count), labels = 200.0
            let y = box.midY - (head.height + gap * 1.4 + labels) / 2
            rise(head, Ink.white, x: box.minX, top: y, t)
            let line = y + head.height + gap * 1.4, first = box.minX + big, along = column * Double(count - 1)
            pen.fill(CGRect(x: first, y: line - 1.5, width: along * Motion.arrive(t, after: 0.1, in: 0.9), height: 3), Ink.white.at(0.22))
            pen.fill(CGRect(x: first, y: line - 3, width: along * reached, height: 6), accent)
            for (i, text) in steps.enumerated() {
                let x = first + column * Double(i)
                node(CGPoint(x: x, y: line), i)
                let label = block(text, 62, width: column - 50, rows: 3, step: 1.14, weight: .bold)
                rise(label, Ink.white, x: x - big, top: line + 62, lit(i))
            }
            return
        }
        let row = min(format == .tall ? 176 : 150, (box.height - head.height - gap) / Double(count))
        let y = box.midY - (head.height + gap + row * Double(count)) / 2
        rise(head, Ink.white, x: box.minX, top: y, t)
        let first = y + head.height + gap + row / 2, along = row * Double(count - 1), x = box.minX + big, from = x + big + 48
        pen.fill(CGRect(x: x - 1.5, y: first, width: 3, height: along * Motion.arrive(t, after: 0.1, in: 0.9)), Ink.white.at(0.22))
        pen.fill(CGRect(x: x - 3, y: first, width: 6, height: along * reached), accent)
        for (i, text) in steps.enumerated() {
            let middle = first + row * Double(i)
            node(CGPoint(x: x, y: middle), i)
            let label = block(text, row * 0.4, width: box.maxX - from, rows: 2, weight: .bold)
            rise(label, Ink.white, x: from, top: middle - label.height / 2, lit(i))
        }
    }

    /// A box that you see being typed in. The words go to their own line from the start, so
    /// nothing jumps while it is typed.
    private func typing(_ text: String, _ heading: String, _ t: Double, _ length: Double) {
        let head = headline(heading), gap = head.size * 0.55
        let most = format == .tall ? 66.0 : 60, inside = box.width - 112
        func font(_ size: Double) -> NSFont { .systemFont(ofSize: size, weight: .medium) }
        let rowsThatFit = beside ? 4 : 5
        var size = most
        while size > 24, Pen.wrap(text, font(size), width: inside, even: false).count > rowsThatFit { size *= 0.95 }
        let rows = Pen.wrap(text, font(size), width: inside, even: false), step = size * 1.34
        let height = step * Double(max(rows.count, 2)) + 176
        let y = box.midY - (head.height + gap + height) / 2
        rise(head, Ink.white, x: box.minX, top: y, t)

        let p = Motion.arrive(t, after: 0.1, in: 0.6)
        let field = CGRect(x: box.minX, y: y + head.height + gap, width: box.width, height: height)
        let letters = rows.reduce(0) { $0 + $1.count }
        let typed = Double(letters) * min(max((t - 0.55) / min(max(0.8, length * 0.72 - 0.55), Double(letters) / 9), 0), 1)
        let sent = Motion.arrive(t, after: 0.75 + min(max(0.8, length * 0.72 - 0.55), Double(letters) / 9), in: 0.4)
        pen.faded(p) {
            pen.fill(field, radius: 30, Ink.deck)
            pen.outline(field.insetBy(dx: 1.5, dy: 1.5), radius: 29, sent > 0 ? accent.at(0.3 + 0.7 * sent) : Ink.white.at(0.3), width: 3)
        }
        var left = Int(typed)
        var cursor = CGPoint(x: field.minX + 56, y: field.minY + 52 + step / 2)
        for (i, row) in rows.enumerated() where left > 0 {
            let shown = String(row.prefix(left)), middle = field.minY + 52 + step * (Double(i) + 0.5)
            pen.draw(Pen.line(shown, font(size), Ink.white), x: field.minX + 56, baseline: middle + font(size).capHeight / 2)
            cursor = CGPoint(x: field.minX + 56 + Pen.width(shown, font(size)) + 6, y: middle)
            left -= row.count
        }
        if sent <= 0, p > 0.5, typed > 0 && typed < Double(letters) || Int(t * 2.4) % 2 == 0 {
            pen.fill(CGRect(x: cursor.x, y: cursor.y - size * 0.5, width: 5, height: size), radius: 2.5, accent)
        }
        let button = CGPoint(x: field.maxX - 72, y: field.maxY - 68), press = sent > 0 && sent < 1 ? 1 - 0.14 * sin(sent * .pi) : 1
        pen.faded(p) {
            pen.dot(button, radius: 38 * press, typed >= Double(letters) ? accent : Ink.white.at(0.16))
            let arrow = typed >= Double(letters) ? Ink.void : Ink.white.at(0.55)
            pen.stroke([CGPoint(x: button.x, y: button.y + 16), CGPoint(x: button.x, y: button.y - 16)], arrow, width: 6)
            pen.stroke([CGPoint(x: button.x - 13, y: button.y - 3), CGPoint(x: button.x, y: button.y - 16), CGPoint(x: button.x + 13, y: button.y - 3)], arrow, width: 6)
        }
        if sent > 0, sent < 1 { pen.ring(button, radius: 38 + 60 * sent, accent.at(1 - sent), width: 5) }
    }

    // MARK: A shot that is still to film

    /// Like looking through a camera at what should be there. Only you see this, never the finished video.
    func drawToFilm(_ idea: String) {
        pen.fill(all, Ink.void)
        let frame = format == .tall ? CGRect(x: 110, y: 420, width: 860, height: 860) : CGRect(x: 320, y: 130, width: 1280, height: 720), arm = 90.0
        for (x, y, dx, dy) in [(frame.minX, frame.minY, 1.0, 1.0), (frame.maxX, frame.minY, -1, 1), (frame.minX, frame.maxY, 1, -1), (frame.maxX, frame.maxY, -1, -1)] {
            pen.stroke([CGPoint(x: x + dx * arm, y: y), CGPoint(x: x, y: y), CGPoint(x: x, y: y + dy * arm)], Ink.white.at(0.8), width: 6)
        }
        let label = Lettering.instrument(size: 34), top = frame.minY + 64
        pen.dot(CGPoint(x: frame.minX + 66, y: top - 11), radius: 10, Ink.colour(1, 0.3, 0.28))
        pen.draw(Pen.line("STILL TO FILM", label, Ink.white, spaced: 5), x: frame.minX + 92, baseline: top)
        let text = block(idea, format == .tall ? 68 : 64, width: frame.width - 140, rows: 5, step: 1.2, weight: .semibold)
        for (i, row) in text.rows.enumerated() {
            pen.draw(Pen.line(row, text.font, Ink.white), x: frame.minX + 70, baseline: frame.midY - text.height / 2 + text.step * (Double(i) + 0.5) + text.font.capHeight / 2)
        }
    }
}

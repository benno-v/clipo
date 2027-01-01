import Foundation

/// The Markdown that Claude writes an article in, taken apart so you can read it here, copy it with its
/// headings, and get it as a Word document. It knows what an article needs: headings, lists, steps,
/// quotes, prompts and other code, bold, italic and links. Anything else stays the text that it is.
enum Markup {
    /// Words next to each other that look the same.
    struct Run: Sendable, Equatable {
        var text: String
        var isBold = false
        var isItalic = false
        var isCode = false
        /// Only ever a web address.
        var link: URL?
        /// Something between square brackets that only you can fill in, such as [YouTube link].
        var isGap = false
    }

    struct Block: Sendable, Equatable {
        enum Kind: Sendable, Equatable {
            /// 1 is the biggest.
            case heading(Int)
            case words, bullets
            /// The number of the first one. Steps go on counting after a prompt in between.
            case steps(from: Int)
            case quote, code
        }

        var kind: Kind
        /// One for each point of a list, and otherwise just one.
        var items: [[Run]]
    }

    // MARK: - Reading

    static func blocks(_ text: String) -> [Block] {
        /// A block whose words haven't been looked at yet.
        struct Piece {
            var kind: Block.Kind
            var items: [String]
        }
        var pieces: [Piece] = []
        /// The line before this one belongs to the last piece, and so can this one.
        var goesOn = false
        /// The lines of a prompt, while it is being read.
        var code: (fence: String, indent: Int, lines: [String])?

        func add(_ kind: Block.Kind, _ item: String) {
            pieces.append(Piece(kind: kind, items: [item]))
            goesOn = true
        }

        for line in text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n") {
            let words = line.trimmingCharacters(in: .whitespaces), indent = line.prefix { $0 == " " }.count
            if let open = code {
                if words.hasPrefix(open.fence), words.allSatisfy({ $0 == open.fence.first }) {
                    add(.code, open.lines.joined(separator: "\n"))
                    (code, goesOn) = (nil, false)
                } else {
                    code?.lines.append(String(line.dropFirst(min(indent, open.indent))))
                }
            } else if words.hasPrefix("```") || words.hasPrefix("~~~") {
                code = (String(words.prefix { $0 == words.first }), indent, [])
            } else if words.isEmpty || isRule(words) {
                goesOn = false
            } else if let heading = match("^(#{1,6}) +(.*?)[ #]*$", words) {
                add(.heading(min(heading[0].count, 3)), heading[1])
                goesOn = false
            } else if let point = match("^[-*+•] +(.*)$", words) {
                if let last = pieces.last, last.kind == .bullets {
                    pieces[pieces.count - 1].items.append(point[0])
                    goesOn = true
                } else {
                    add(.bullets, point[0])
                }
            } else if let step = match("^([0-9]{1,3})[.)] +(.*)$", words) {
                if let last = pieces.last, case .steps = last.kind {
                    pieces[pieces.count - 1].items.append(step[1])
                    goesOn = true
                } else {
                    add(.steps(from: Int(step[0]) ?? 1), step[1])
                }
            } else if words.hasPrefix(">") {
                let said = words.drop { $0 == ">" }.trimmingCharacters(in: .whitespaces)
                if goesOn, pieces.last?.kind == .quote { extend(&pieces[pieces.count - 1].items, with: said) } else { add(.quote, said) }
            } else if goesOn, let last = pieces.last, last.kind != .code {
                extend(&pieces[pieces.count - 1].items, with: words)
            } else {
                add(.words, words)
            }
        }
        // A prompt that is never closed goes on to the end.
        if let code { add(.code, code.lines.joined(separator: "\n")) }
        return pieces.compactMap { piece in
            let items = piece.kind == .code ? piece.items.map { [Run(text: $0)] } : piece.items.map(runs)
            return items.contains { !$0.isEmpty } ? Block(kind: piece.kind, items: items.filter { !$0.isEmpty }) : nil
        }
    }

    private static func extend(_ items: inout [String], with words: String) { items[items.count - 1] += (items[items.count - 1].isEmpty ? "" : " ") + words }

    /// A line across the page, such as "---".
    private static func isRule(_ line: String) -> Bool { line.count >= 3 && "-*_".contains(line[line.startIndex]) && Set(line.filter { $0 != " " }).count == 1 }

    /// What is in the brackets of a pattern that fits the whole line.
    private static func match(_ pattern: String, _ line: String) -> [String]? {
        let all = NSRange(line.startIndex..., in: line)
        guard let found = try? NSRegularExpression(pattern: pattern).firstMatch(in: line, range: all) else { return nil }
        return (1..<found.numberOfRanges).map { Range(found.range(at: $0), in: line).map { String(line[$0]) } ?? "" }
    }

    /// The bold, italic, code and links inside one paragraph.
    static func runs(_ text: String) -> [Run] {
        let all = Array(text)
        var runs: [Run] = [], now = Run(text: ""), i = 0

        func finish(_ other: Run? = nil) {
            runs += parted(now)
            now.text = ""
            if let other, !other.text.isEmpty { runs.append(other) }
        }
        func isBlank(_ at: Int) -> Bool { !all.indices.contains(at) || all[at].isWhitespace }
        func isWord(_ at: Int) -> Bool { all.indices.contains(at) && (all[at].isLetter || all[at].isNumber) }
        func next(_ what: String, from start: Int) -> Int? {
            let what = Array(what)
            guard start + what.count <= all.count else { return nil }
            return (start...(all.count - what.count)).first { Array(all[$0..<$0 + what.count]) == what }
        }
        /// The marks can end something here, such as the last ** of **this**.
        func ends(_ mark: Character, _ length: Int, at place: Int) -> Bool {
            !isBlank(place - 1) && (mark == "*" || !isWord(place + length))
        }
        func begins(_ mark: Character, _ length: Int, at place: Int) -> Bool {
            guard !isBlank(place + length), mark == "*" || !isWord(place - 1) else { return false }
            var from = place + length + 1
            while let end = next(String(repeating: mark, count: length), from: from) {
                if ends(mark, length, at: end) { return true }
                from = end + 1
            }
            return false
        }

        while i < all.count {
            let one = all[i]
            if one == "\\", i + 1 < all.count, "\\`*_{}[]()#+-.!<>~|".contains(all[i + 1]) {
                now.text.append(all[i + 1])
                i += 2
            } else if one == "`" {
                let ticks = all[i...].prefix { $0 == "`" }.count
                if let end = next(String(repeating: "`", count: ticks), from: i + ticks) {
                    var code = now
                    (code.text, code.isCode) = (String(all[(i + ticks)..<end]).trimmingCharacters(in: .whitespaces), true)
                    finish(code)
                    i = end + ticks
                } else {
                    now.text += String(repeating: "`", count: ticks)
                    i += ticks
                }
            } else if one == "[", let middle = next("](", from: i), let end = closing(all, from: middle + 2), !all[(i + 1)..<middle].contains("[") {
                let label = String(all[(i + 1)..<middle]), target = String(all[(middle + 2)..<end])
                let link = web(target)
                finish()
                for run in Self.runs(label) {
                    runs.append(Run(text: run.text, isBold: run.isBold || now.isBold, isItalic: run.isItalic || now.isItalic, isCode: run.isCode, link: link))
                }
                // Not an address (yet), so you still see what should have been there.
                if link == nil { now.text = " (\(target))" }
                i = end + 1
            } else if let address = address(in: all, at: i), !isWord(i - 1) {
                var run = now
                (run.text, run.link) = (address.text, address.link)
                finish(run)
                i = address.end
            } else if one == "*" || one == "_" {
                let isDouble = i + 1 < all.count && all[i + 1] == one
                if isDouble, now.isBold ? ends(one, 2, at: i) : begins(one, 2, at: i) {
                    finish()
                    now.isBold.toggle()
                    i += 2
                } else if !isDouble, now.isItalic ? ends(one, 1, at: i) : begins(one, 1, at: i) {
                    finish()
                    now.isItalic.toggle()
                    i += 1
                } else {
                    now.text.append(one)
                    i += 1
                }
            } else {
                now.text.append(one)
                i += 1
            }
        }
        finish()
        return runs
    }

    /// The same for a text without any marks, such as a post on X.
    static func plainRuns(_ text: String) -> [Run] { parted(Run(text: text)) }

    /// Takes apart what you still have to fill in and the words around it.
    private static func parted(_ run: Run) -> [Run] {
        var parts: [Run] = [], rest = run.text[...]
        func add(_ text: Substring, isGap: Bool) {
            guard !text.isEmpty else { return }
            var part = run
            (part.text, part.isGap) = (String(text), isGap)
            parts.append(part)
        }
        while let gap = rest.range(of: #"\[[^\[\]\n]{2,80}\]"#, options: .regularExpression) {
            add(rest[..<gap.lowerBound], isGap: false)
            add(rest[gap], isGap: true)
            rest = rest[gap.upperBound...]
        }
        add(rest, isGap: false)
        return parts
    }

    /// Where the address of a link ends. It can have brackets in it.
    private static func closing(_ all: [Character], from start: Int) -> Int? {
        var depth = 0
        for i in start..<max(start, all.count) {
            if all[i] == "(" { depth += 1 }
            if all[i] == ")" {
                if depth == 0 { return i }
                depth -= 1
            }
        }
        return nil
    }

    /// An address that is written out, by itself or between < and >.
    private static func address(in all: [Character], at start: Int) -> (text: String, link: URL, end: Int)? {
        let isWrapped = all[start] == "<", from = isWrapped ? start + 1 : start
        guard all.indices.contains(from), all[from] == "h" else { return nil }
        var text = String(all[from...].prefix { !$0.isWhitespace && !"<>\"“”`".contains($0) })
        guard text.hasPrefix("http") else { return nil }
        if isWrapped {
            let end = from + text.count
            guard all.indices.contains(end), all[end] == ">", let link = web(text) else { return nil }
            return (text, link, end + 1)
        }
        // A full stop or a bracket after an address isn't part of it.
        while let last = text.last, ".,;:!?'’*_".contains(last) || last == ")" && !text.contains("(") || last == "]" { text.removeLast() }
        return web(text).map { (text, $0, from + text.count) }
    }

    /// A link that opens a web page, or nil. Nothing else is ever a link.
    static func web(_ text: String) -> URL? {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard text.count <= 2000, !text.contains(where: \.isWhitespace), let url = URL(string: text), let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme), url.host?.isEmpty == false else { return nil }
        return url
    }

    // MARK: - Writing

    /// For the clipboard, so headings, lists and links come along when you paste it.
    static func html(_ blocks: [Block]) -> String {
        func words(_ runs: [Run]) -> String {
            runs.map { run in
                var text = escaped(run.text)
                if run.isCode { text = "<code>\(text)</code>" }
                if run.isItalic { text = "<em>\(text)</em>" }
                if run.isBold { text = "<strong>\(text)</strong>" }
                return run.link.map { "<a href=\"\(escaped($0.absoluteString))\">\(text)</a>" } ?? text
            }.joined()
        }
        func list(_ items: [[Run]]) -> String { items.map { "<li>\(words($0))</li>" }.joined() }
        return blocks.map { block in
            switch block.kind {
            case .heading(let level): "<h\(level)>\(words(block.items[0]))</h\(level)>"
            case .words: "<p>\(words(block.items[0]))</p>"
            case .bullets: "<ul>\(list(block.items))</ul>"
            case .steps(let first): "<ol\(first == 1 ? "" : " start=\"\(first)\"")>\(list(block.items))</ol>"
            case .quote: "<blockquote><p>\(words(block.items[0]))</p></blockquote>"
            case .code: "<pre><code>\(escaped(block.items[0].map(\.text).joined()))</code></pre>"
            }
        }.joined(separator: "\n")
    }

    static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// Without any marks, for a place that only takes plain text.
    static func plain(_ blocks: [Block]) -> String {
        func words(_ runs: [Run]) -> String {
            var text = ""
            for (i, run) in runs.enumerated() {
                text += run.text
                // The address comes after the last words of the link.
                if let link = run.link, run.text != link.absoluteString, i + 1 == runs.count || runs[i + 1].link != link { text += " (\(link.absoluteString))" }
            }
            return text
        }
        return blocks.map { block in
            switch block.kind {
            case .bullets: block.items.map { "- " + words($0) }.joined(separator: "\n")
            case .steps(let first): block.items.enumerated().map { "\(first + $0.offset). \(words($0.element))" }.joined(separator: "\n")
            default: words(block.items[0])
            }
        }.joined(separator: "\n\n")
    }
}

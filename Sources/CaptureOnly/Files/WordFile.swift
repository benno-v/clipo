import Foundation

/// Makes a Word document (.docx), which also opens in Pages and Google Docs. Such a file is a zip with a
/// few small text files in it, so the app needs nobody else's code for it. There is nothing about you in
/// it: no name, no date and no name of your Mac.
struct WordFile {
    /// How a paragraph looks. These are Word's own names for it, so headings are still headings after you
    /// paste them somewhere else.
    enum Style: String, CaseIterable {
        case title = "Title", subtitle = "Subtitle", big = "Heading1", middle = "Heading2", small = "Heading3"
        case words = "Normal", list = "ListParagraph", quote = "Quote", code = "Code", hint = "Hint"

        /// In half points, the way Word counts.
        var size: Int {
            switch self {
            case .title: 44
            case .big: 32
            case .middle: 28
            case .subtitle: 26
            case .small: 24
            case .words, .list, .quote: 22
            case .code, .hint: 19
            }
        }

        var isBold: Bool { [.title, .big, .middle, .small].contains(self) }
    }

    private var body = ""
    /// The web addresses that links go to.
    private var links: [String] = []
    /// The first number of every list of steps, because each one counts for itself.
    private var steps: [Int] = []

    // MARK: - What is in it

    mutating func add(_ style: Style, _ text: String) { add(style, [Markup.Run(text: text)]) }

    /// Every line of a plain text is a paragraph, so it comes out of Word the way it went in.
    mutating func add(lines text: String) {
        for line in text.components(separatedBy: "\n") { add(.words, Markup.plainRuns(line)) }
    }

    mutating func add(_ blocks: [Markup.Block]) {
        for block in blocks {
            switch block.kind {
            case .heading(let level): add([.big, .middle, .small][min(max(level, 1), 3) - 1], block.items[0])
            case .words: add(.words, block.items[0])
            case .quote: add(.quote, block.items[0])
            case .code: add(.code, block.items[0])
            case .bullets: block.items.forEach { add(.list, $0, list: 1) }
            case .steps(let first):
                steps.append(first)
                block.items.forEach { add(.list, $0, list: steps.count + 1) }
            }
        }
    }

    private mutating func add(_ style: Style, _ runs: [Markup.Run], list: Int? = nil) {
        let number = list.map { "<w:numPr><w:ilvl w:val=\"0\"/><w:numId w:val=\"\($0)\"/></w:numPr>" } ?? ""
        body += "<w:p><w:pPr><w:pStyle w:val=\"\(style.rawValue)\"/>\(number)</w:pPr>"
        for run in runs { body += words(run, in: style) }
        body += "</w:p>"
    }

    private mutating func words(_ run: Markup.Run, in style: Style) -> String {
        var look = ""
        if run.link != nil { look += "<w:rStyle w:val=\"Hyperlink\"/>" }
        if run.isCode { look += "<w:rFonts w:ascii=\"Courier New\" w:hAnsi=\"Courier New\" w:cs=\"Courier New\"/>" }
        // TextEdit doesn't look at the styles, so a heading also says by itself that it is big and bold.
        if run.isBold || style.isBold { look += "<w:b/>" }
        if run.isItalic { look += "<w:i/>" }
        if style.size != Style.words.size { look += "<w:sz w:val=\"\(style.size)\"/>" }
        // What you still have to fill in stands out.
        if run.isGap, style != .code { look += "<w:highlight w:val=\"yellow\"/>" }
        let lines = run.text.components(separatedBy: "\n").map { "<w:t xml:space=\"preserve\">\(Self.clean($0))</w:t>" }.joined(separator: "<w:br/>")
        let text = "<w:r>\(look.isEmpty ? "" : "<w:rPr>\(look)</w:rPr>")\(lines)</w:r>"
        guard let link = run.link else { return text }
        let address = link.absoluteString
        let place = links.firstIndex(of: address) ?? links.count
        if place == links.count { links.append(address) }
        return "<w:hyperlink r:id=\"link\(place + 1)\">\(text)</w:hyperlink>"
    }

    /// Word refuses a file with characters in it that XML doesn't know.
    private static func clean(_ text: String) -> String {
        Markup.escaped(String(String.UnicodeScalarView(text.unicodeScalars.filter { $0.value >= 0x20 && $0.value != 0xFFFE && $0.value != 0xFFFF || $0 == "\t" })))
    }

    // MARK: - The file

    var data: Data {
        let start = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
        let w = "xmlns:w=\"\(Links.Word.text)\"", office = Links.Word.office, package = Links.Word.package
        let type = "application/vnd.openxmlformats-officedocument.wordprocessingml"
        let parts = ["styles", "numbering", "settings"]
        let links = links.enumerated().map { i, link in
            "<Relationship Id=\"link\(i + 1)\" Type=\"\(office)/hyperlink\" Target=\"\(Self.clean(link))\" TargetMode=\"External\"/>"
        }
        return Zip.data([
            ("[Content_Types].xml", start + "<Types xmlns=\"\(package)/content-types\">"
                + "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>"
                + "<Default Extension=\"xml\" ContentType=\"application/xml\"/>"
                + "<Override PartName=\"/word/document.xml\" ContentType=\"\(type).document.main+xml\"/>"
                + parts.map { "<Override PartName=\"/word/\($0).xml\" ContentType=\"\(type).\($0)+xml\"/>" }.joined() + "</Types>"),
            ("_rels/.rels", start + "<Relationships xmlns=\"\(package)/relationships\">"
                + "<Relationship Id=\"document\" Type=\"\(office)/officeDocument\" Target=\"word/document.xml\"/></Relationships>"),
            ("word/document.xml", start + "<w:document \(w) xmlns:r=\"\(office)\"><w:body>\(body)"
                + "<w:sectPr><w:pgSz w:w=\"11906\" w:h=\"16838\"/><w:pgMar w:top=\"1300\" w:right=\"1440\" w:bottom=\"1300\" w:left=\"1440\" w:header=\"708\" w:footer=\"708\" w:gutter=\"0\"/>"
                + "</w:sectPr></w:body></w:document>"),
            ("word/_rels/document.xml.rels", start + "<Relationships xmlns=\"\(package)/relationships\">"
                + parts.map { "<Relationship Id=\"\($0)\" Type=\"\(office)/\($0)\" Target=\"\($0).xml\"/>" }.joined() + links.joined() + "</Relationships>"),
            ("word/styles.xml", start + "<w:styles \(w)>\(Self.styles)</w:styles>"),
            ("word/numbering.xml", start + "<w:numbering \(w)>\(numbering)</w:numbering>"),
            // Without this, Word says that the file comes from a very old version.
            ("word/settings.xml", start + "<w:settings \(w)><w:compat><w:compatSetting w:name=\"compatibilityMode\" "
                + "w:uri=\"\(Links.Word.version)\" w:val=\"15\"/></w:compat></w:settings>"),
        ].map { ($0.0, Data($0.1.utf8)) })
    }

    private static let styles: String = {
        /// Distances are in twentieths of a point.
        func style(_ id: Style, _ name: String, before: Int = 0, after: Int, colour: String = "1A1A1F", font: String = "", frame: String = "", indent: String = "") -> String {
            let kind = id == .words ? "w:default=\"1\" " : "", base = id == .words ? "" : "<w:basedOn w:val=\"Normal\"/>"
            return "<w:style w:type=\"paragraph\" \(kind)w:styleId=\"\(id.rawValue)\"><w:name w:val=\"\(name)\"/>\(base)<w:qFormat/>"
                // A heading never ends a page.
                + "<w:pPr>\(before > 0 ? "<w:keepNext/>" : "")\(frame)<w:spacing w:before=\"\(before)\" w:after=\"\(after)\" w:line=\"288\" w:lineRule=\"auto\"/>\(indent)</w:pPr>"
                + "<w:rPr>\(font)\(id.isBold ? "<w:b/>" : "")<w:color w:val=\"\(colour)\"/><w:sz w:val=\"\(id.size)\"/></w:rPr></w:style>"
        }
        func font(_ name: String) -> String { "<w:rFonts w:ascii=\"\(name)\" w:hAnsi=\"\(name)\" w:cs=\"\(name)\"/>" }
        return "<w:docDefaults><w:rPrDefault><w:rPr>\(font("Arial"))<w:sz w:val=\"22\"/></w:rPr></w:rPrDefault></w:docDefaults>"
            + style(.words, "Normal", after: 160)
            + style(.title, "Title", after: 120)
            + style(.subtitle, "Subtitle", after: 280, colour: "5A5A66")
            + style(.big, "heading 1", before: 360, after: 120)
            + style(.middle, "heading 2", before: 320, after: 120)
            + style(.small, "heading 3", before: 280, after: 100)
            + style(.list, "List Paragraph", after: 80, indent: "<w:ind w:left=\"500\" w:hanging=\"300\"/>")
            + style(.quote, "Quote", after: 160, colour: "44444F", indent: "<w:ind w:left=\"500\" w:right=\"500\"/>")
            + style(.code, "Code", after: 200, font: font("Courier New"), frame: "<w:shd w:val=\"clear\" w:color=\"auto\" w:fill=\"F2F2F5\"/>")
            + style(.hint, "Hint", after: 160, colour: "7A7A86")
            + "<w:style w:type=\"character\" w:styleId=\"Hyperlink\"><w:name w:val=\"Hyperlink\"/><w:rPr><w:color w:val=\"1155CC\"/><w:u w:val=\"single\"/></w:rPr></w:style>"
    }()

    private var numbering: String {
        func list(_ id: Int, _ format: String, _ text: String) -> String {
            "<w:abstractNum w:abstractNumId=\"\(id)\"><w:multiLevelType w:val=\"singleLevel\"/><w:lvl w:ilvl=\"0\"><w:start w:val=\"1\"/><w:numFmt w:val=\"\(format)\"/>"
                + "<w:lvlText w:val=\"\(text)\"/><w:lvlJc w:val=\"left\"/><w:pPr><w:ind w:left=\"500\" w:hanging=\"300\"/></w:pPr></w:lvl></w:abstractNum>"
        }
        return list(0, "bullet", "•") + list(1, "decimal", "%1.") + "<w:num w:numId=\"1\"><w:abstractNumId w:val=\"0\"/></w:num>"
            + steps.enumerated().map { i, first in
                "<w:num w:numId=\"\(i + 2)\"><w:abstractNumId w:val=\"1\"/><w:lvlOverride w:ilvl=\"0\"><w:startOverride w:val=\"\(first)\"/></w:lvlOverride></w:num>"
            }.joined()
    }
}

/// The plainest zip there is: files one after the other, and a list of them at the end.
enum Zip {
    static func data(_ files: [(name: String, data: Data)]) -> Data {
        var all = Data(), list = Data()
        func put(_ numbers: [(Int, bytes: Int)], in data: inout Data) {
            for (number, bytes) in numbers { for i in 0..<bytes { data.append(UInt8(truncatingIfNeeded: number >> (8 * i))) } }
        }
        for file in files {
            let name = Data(file.name.utf8), place = all.count
            // Version 2.0, plain names, not pressed together, and the first date that a zip knows: 1 January 1980.
            let about: [(Int, bytes: Int)] = [(20, 2), (0, 2), (0, 2), (0, 2), (0x21, 2), (Int(check(file.data)), 4), (file.data.count, 4), (file.data.count, 4), (name.count, 2), (0, 2)]
            put([(0x0403_4B50, 4)] + about, in: &all)
            all += name + file.data
            put([(0x0201_4B50, 4), (20, 2)] + about + [(0, 2), (0, 2), (0, 2), (0, 4), (place, 4)], in: &list)
            list += name
        }
        let place = all.count
        all += list
        put([(0x0605_4B50, 4), (0, 2), (0, 2), (files.count, 2), (files.count, 2), (list.count, 4), (place, 4), (0, 2)], in: &all)
        return all
    }

    private static let table: [UInt32] = (0..<256).map { n in (0..<8).reduce(UInt32(n)) { c, _ in c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 } }

    /// CRC-32, with which whoever opens a zip sees that nothing in it got damaged.
    static func check(_ data: Data) -> UInt32 {
        ~data.reduce(~0) { c, byte in table[Int((c ^ UInt32(byte)) & 0xFF)] ^ (c >> 8) }
    }
}

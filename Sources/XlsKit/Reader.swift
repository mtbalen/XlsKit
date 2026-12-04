import Foundation

struct Relationship: Sendable {
    let type: String
    let target: String
    let external: Bool
}

/// Reads a .xlsx (or .xlsm, .xltx) into an `XlsWorkbook`: the workbook part and the parts it refers to. Elements it
/// doesn't know are passed over; they stay in the file, which reading doesn't change.
public enum XlsReader {
    public enum Sheets: Sendable {
        /// Every sheet read now.
        case all
        /// The workbook, its styles and strings now, each sheet's cells when `loaded()` asks for them.
        case onDemand
    }

    public static func read(_ url: URL, sheets: Sheets = .all) throws -> XlsWorkbook {
        let data: Data
        do { data = try Data(contentsOf: url, options: .mappedIfSafe) } catch {
            throw XlsError.unreadable("the file can't be opened")
        }
        return try read(data, sheets: sheets)
    }

    public static func read(_ data: Data, sheets: Sheets = .all) throws -> XlsWorkbook {
        if data.starts(with: [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) {
            // A compound file: an encrypted .xlsx has an EncryptionInfo stream, named in UTF-16 in its directory.
            let encrypted = data.range(of: Data("EncryptionInfo".utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })) != nil
            throw XlsError.unreadable(encrypted ? "it's protected with a password (encrypted), which XlsKit can't open"
                                                : "it's an older Excel file (.xls), which XlsKit doesn't read yet")
        }
        let zip: ZipFile
        do { zip = try ZipFile(data: data) } catch let failure as ZipFile.Failure {
            throw XlsError.unreadable(describe(failure))
        }
        return try read(zip, sheets: sheets)
    }

    public static func read(_ zip: ZipFile, sheets: Sheets = .all) throws -> XlsWorkbook {
        do {
            var budget = ZipFile.maxArchiveBytes
            var workbook = try WorkbookReader.read(zip, budget: &budget)
            if case .all = sheets {
                for i in workbook.sheets.indices {
                    try SheetReader.load(&workbook.sheets[i], budget: &budget)
                }
            }
            return workbook
        } catch let failure as ZipFile.Failure {
            throw XlsError.unreadable(describe(failure))
        } catch is XMLScanner.Malformed {
            throw XlsError.unreadable("a part isn't well-formed XML, or declares a DTD, which Excel never does")
        }
    }

    static func describe(_ failure: ZipFile.Failure) -> String {
        switch failure {
        case .notZip: "it isn't an Excel workbook (.xlsx) inside"
        case .unsupported: "it's packed in a way Excel doesn't use (encrypted, or over 4 GB)"
        case .corrupt: "the file is damaged"
        case .tooBig: "it's far bigger unpacked than a workbook should be"
        case .badName(let name): "it holds a part with a name that isn't allowed (\(name))"
        case .duplicateName(let name): "it holds two parts named \(name)"
        }
    }
}

extension XlsSheet {
    /// The sheet with its cells read, for a workbook read `.onDemand` (a sheet already read comes back as it is).
    public func loaded() throws -> XlsSheet {
        guard !isLoaded else { return self }
        var sheet = self
        var budget = ZipFile.maxArchiveBytes
        do { try SheetReader.load(&sheet, budget: &budget) } catch let failure as ZipFile.Failure {
            throw XlsError.unreadable(XlsReader.describe(failure))
        } catch is XMLScanner.Malformed {
            throw XlsError.unreadable("the sheet isn't well-formed XML")
        }
        return sheet
    }
}

extension XlsSheet {
    /// Reads the sheet's rows one at a time without keeping them, for a sheet too large to hold or when only its first
    /// rows are wanted: `body` is given each row as it comes, and stops the reading by returning false. Rows come in
    /// the file's order (Excel writes them top to bottom), each with its cells in order; the sheet's comments, links
    /// and tables aren't read. A sheet already loaded gives the rows it holds.
    public func forEachRow(_ body: (XlsRow) throws -> Bool) throws {
        if isLoaded {
            for row in rows { if try !body(row) { return } }
            return
        }
        var sheet = self
        var budget = ZipFile.maxArchiveBytes
        do {
            try withoutActuallyEscaping(body) { each in try SheetReader.load(&sheet, budget: &budget, each: each) }
        } catch let failure as ZipFile.Failure {
            throw XlsError.unreadable(XlsReader.describe(failure))
        } catch is XMLScanner.Malformed {
            throw XlsError.unreadable("the sheet isn't well-formed XML")
        }
    }
}

extension XlsWorkbook {
    /// The workbook with every sheet's cells read.
    public func loaded() throws -> XlsWorkbook {
        var workbook = self
        workbook.sheets = try sheets.map { try $0.loaded() }
        return workbook
    }
}

enum Parts {
    /// A part's relationships (`_rels/x.xml.rels` beside it; the package's own for ""), targets made part names.
    static func relationships(in zip: ZipFile, for part: String, budget: inout Int) throws -> [String: Relationship] {
        let folder = (part as NSString).deletingLastPathComponent
        let file = (part as NSString).lastPathComponent
        let name = folder.isEmpty ? "_rels/\(file).rels" : "\(folder)/_rels/\(file).rels"
        guard let data = try zip.read(part.isEmpty ? "_rels/.rels" : name, budget: &budget) else { return [:] }
        var scanner = try XMLScanner(data)
        var out: [String: Relationship] = [:]
        while let event = try scanner.next() {
            guard case .start(let tag) = event, tag.name == "Relationship", let id = tag.attr("Id"),
                  let type = tag.attr("Type"), let target = tag.attr("Target") else { continue }
            let external = tag.attr("TargetMode") == "External"
            out[id] = Relationship(type: type, target: external ? target : resolve(target, from: folder), external: external)
        }
        return out
    }

    /// A relationship's target as a part name: from the package's root when it starts with "/", else from the folder
    /// of the part it's for, with ".." taken up a level (never above the root).
    static func resolve(_ target: String, from folder: String) -> String {
        var parts = target.hasPrefix("/") ? [] : folder.split(separator: "/").map(String.init)
        for piece in target.split(separator: "/") {
            if piece == ".." { _ = parts.popLast() } else if piece != "." { parts.append(String(piece)) }
        }
        return parts.joined(separator: "/").removingPercentEncoding ?? parts.joined(separator: "/")
    }

    static func first(_ relationships: [String: Relationship], type suffix: String) -> String? {
        relationships.values.filter { !$0.external && $0.type.hasSuffix(suffix) }.map(\.target).sorted().first
    }

    static func flag(_ value: String?, default fallback: Bool = false) -> Bool {
        guard let value else { return fallback }
        return value == "1" || value.lowercased() == "true" || value == "on"
    }
}

enum WorkbookReader {
    static func read(_ zip: ZipFile, budget: inout Int) throws -> XlsWorkbook {
        // The package's relationships name the workbook part; where they're missing or damaged, Excel repairs the
        // file from the part's usual place.
        let package = (try? Parts.relationships(in: zip, for: "", budget: &budget)) ?? [:]
        let named = Parts.first(package, type: "/officeDocument").flatMap { zip.contains($0) ? $0 : nil }
        guard let main = named ?? ["xl/workbook.xml", "xl/workbook.bin"].first(where: zip.contains) else {
            throw XlsError.unreadable("it has no workbook inside")
        }
        if main.hasSuffix(".bin") {
            throw XlsError.unreadable("it's a binary workbook (.xlsb), which XlsKit doesn't read yet")
        }
        let relationships = try Parts.relationships(in: zip, for: main, budget: &budget)
        guard let workbookData = try zip.read(main, budget: &budget) else { throw XlsError.unreadable("it has no workbook inside") }

        // The workbook part: its sheets, names, epoch and the tab shown.
        struct Entry { let name: String; let state: XlsSheet.State; let id: String? }
        var entries: [Entry] = []
        var names: [XlsDefinedName] = []
        var date1904 = false
        var activeTab = 0
        var scanner = try XMLScanner(workbookData)
        var openName: (name: String, sheet: Int?, hidden: Bool, text: String)?
        var sawView = false
        while let event = try scanner.next() {
            switch event {
            case .start(let tag):
                switch tag.name {
                case "workbookPr": date1904 = Parts.flag(tag.attr("date1904"))
                case "workbookView" where !sawView:
                    sawView = true
                    activeTab = tag.attr("activeTab").flatMap { Int($0) } ?? 0
                case "sheet":
                    let state = XlsSheet.State(rawValue: tag.attr("state") ?? "visible") ?? .visible
                    entries.append(Entry(name: tag.attr("name") ?? "Sheet\(entries.count + 1)", state: state,
                                         id: tag.prefixedAttr("id")))
                case "definedName":
                    openName = (tag.attr("name") ?? "", tag.attr("localSheetId").flatMap { Int($0) },
                                Parts.flag(tag.attr("hidden")), "")
                default: break
                }
            case .text(let text):
                if openName != nil { openName!.text += text }
            case .end(let name):
                if name == "definedName", let open = openName {
                    names.append(XlsDefinedName(name: open.name, formula: open.text, sheet: open.sheet, hidden: open.hidden))
                    openName = nil
                }
            }
        }

        var strings: [String] = []
        var rich: [Int: XlsRichText] = [:]
        if let part = Parts.first(relationships, type: "/sharedStrings"), let data = try zip.read(part, budget: &budget) {
            (strings, rich) = try readSharedStrings(data)
        }
        var styles = XlsStyles()
        if let part = Parts.first(relationships, type: "/styles"), let data = try zip.read(part, budget: &budget) {
            styles = try StylesReader.read(data)
        }
        var theme: [UInt32] = []
        if let part = Parts.first(relationships, type: "/theme"), let data = try zip.read(part, budget: &budget) {
            theme = try readTheme(data)
        }
        var persons: [String: String] = [:]
        if let part = Parts.first(relationships, type: "/person"), let data = try zip.read(part, budget: &budget) {
            var scanner = try XMLScanner(data)
            while let event = try scanner.next() {
                if case .start(let tag) = event, tag.name == "person", let id = tag.attr("id") {
                    persons[id] = tag.attr("displayName")
                }
            }
        }
        let book = Book(zip: zip, sharedStrings: strings, richStrings: rich, styles: styles, date1904: date1904,
                        themeColors: theme, persons: persons)

        var sheets: [XlsSheet] = []
        for entry in entries {
            guard let id = entry.id, let relationship = relationships[id], !relationship.external else { continue }
            let kind: XlsSheet.Kind
            switch relationship.type.split(separator: "/").last ?? "" {
            case "chartsheet": kind = .chartsheet
            case "dialogsheet": kind = .dialogsheet
            case "xlMacrosheet", "xlIntlMacrosheet": kind = .macrosheet
            default: kind = .worksheet
            }
            let sheetRelationships = try Parts.relationships(in: zip, for: relationship.target, budget: &budget)
            sheets.append(XlsSheet(name: entry.name, state: entry.state, kind: kind, part: relationship.target,
                                   book: book, relationships: sheetRelationships))
        }
        guard !sheets.isEmpty || !entries.isEmpty else { throw XlsError.unreadable("it has no sheets") }
        return XlsWorkbook(sheets: sheets, definedNames: names,
                           activeSheet: sheets.indices.contains(activeTab) ? activeTab : 0, book: book)
    }

    static func readSharedStrings(_ data: Data) throws -> ([String], [Int: XlsRichText]) {
        var scanner = try XMLScanner(data)
        var strings: [String] = []
        var rich: [Int: XlsRichText] = [:]
        while let event = try scanner.next() {
            // Excel 2007's beta wrote each item as <sstItem>.
            guard case .start(let tag) = event, tag.name == "si" || tag.name == "sstItem" else { continue }
            let (text, runs) = try RichTextReader.read(&scanner, until: tag.name)
            if let runs { rich[strings.count] = runs }
            strings.append(text)
        }
        return (strings, rich)
    }

    /// The theme's colour scheme, in its own order: dk1, lt1, dk2, lt2, accent1–6, hlink, folHlink.
    static func readTheme(_ data: Data) throws -> [UInt32] {
        let order = ["dk1", "lt1", "dk2", "lt2", "accent1", "accent2", "accent3", "accent4", "accent5", "accent6",
                     "hlink", "folHlink"]
        var found: [String: UInt32] = [:]
        var scanner = try XMLScanner(data)
        var inScheme = false
        var current: String?
        while let event = try scanner.next() {
            switch event {
            case .start(let tag):
                if tag.name == "clrScheme" { inScheme = true } else if inScheme, order.contains(String(tag.name)) {
                    current = String(tag.name)
                } else if inScheme, let name = current, found[name] == nil {
                    if tag.name == "srgbClr", let hex = tag.attr("val") { found[name] = UInt32(hex, radix: 16) }
                    if tag.name == "sysClr", let hex = tag.attr("lastClr") { found[name] = UInt32(hex, radix: 16) }
                }
            case .end(let name):
                if name == "clrScheme" { inScheme = false }
                if let open = current, name == open { current = nil }
            case .text: break
            }
            if !inScheme, !found.isEmpty { break }
        }
        guard found.count == order.count else { return [] }
        return order.map { found[$0]! }
    }
}

/// Text in `<si>`, `<is>` or a comment's `<text>`: plain `<t>`, or runs `<r>` with their own fonts. Phonetic guides
/// (`<rPh>`) aren't part of the text.
enum RichTextReader {
    static func read(_ scanner: inout XMLScanner, until container: Substring) throws -> (String, XlsRichText?) {
        var runs: [XlsTextRun] = []
        var plain = ""
        var inText = false
        var phonetic = 0
        var runText: String?
        var font: XlsFont?
        var inProperties = false
        while let event = try scanner.next() {
            switch event {
            case .start(let tag):
                switch tag.name {
                case "rPh": phonetic += 1
                case "r" where phonetic == 0: runText = ""; font = nil
                case "rPr" where runText != nil: inProperties = true; font = XlsFont()
                case "t" where phonetic == 0: inText = true
                default:
                    if inProperties, font != nil { StylesReader.fontProperty(tag, &font!) }
                }
            case .text(let text):
                guard inText else { continue }
                if runText != nil { runText! += text } else { plain += text }
            case .end(let name):
                switch name {
                case container:
                    let text = unescapeXString(plain + runs.map(\.text).joined())
                    let styled = runs.contains { $0.font != nil }
                    return (text, styled ? XlsRichText(runs: runs.map { XlsTextRun(text: unescapeXString($0.text), font: $0.font) }) : nil)
                case "rPh": phonetic -= 1
                case "t": inText = false
                case "rPr": inProperties = false
                case "r" where phonetic == 0:
                    if let text = runText { runs.append(XlsTextRun(text: text, font: font)) }
                    runText = nil
                default: break
                }
            }
        }
        throw XMLScanner.Malformed()
    }
}

enum StylesReader {
    static let edges: Set<Substring> = ["left", "right", "top", "bottom", "diagonal", "start", "end"]

    static func read(_ data: Data) throws -> XlsStyles {
        var styles = XlsStyles()
        var scanner = try XMLScanner(data)
        var section: Substring = ""
        var font: XlsFont?
        var fill: (pattern: String?, fg: XlsColor?, bg: XlsColor?)?
        var border: [String: XlsBorder.Edge] = [:]
        var edge: (name: String, style: String, color: XlsColor?)?
        var inBorder = false
        var diagonals = (up: false, down: false)
        var xf: (numFmt: Int, font: Int, fill: Int, border: Int, alignment: XlsAlignment, locked: Bool, hidden: Bool)?
        while let event = try scanner.next() {
            switch event {
            case .start(let tag):
                switch tag.name {
                case "numFmts", "fonts", "fills", "borders", "cellXfs", "cellStyleXfs", "dxfs", "cellStyles", "colors",
                     "extLst", "tableStyles":
                    section = tag.name
                case "numFmt" where section == "numFmts":
                    if let id = tag.attr("numFmtId").flatMap({ Int($0) }), let code = tag.attr("formatCode") {
                        styles.numberFormats[id] = code
                    }
                case "font" where section == "fonts": font = XlsFont()
                case "fill" where section == "fills": fill = (nil, nil, nil)
                case "patternFill" where fill != nil: fill!.pattern = tag.attr("patternType") ?? "none"
                case "fgColor" where fill != nil: fill!.fg = color(tag)
                case "bgColor" where fill != nil: fill!.bg = color(tag)
                case "border" where section == "borders":
                    inBorder = true; border = [:]
                    diagonals = (Parts.flag(tag.attr("diagonalUp")), Parts.flag(tag.attr("diagonalDown")))
                case let name where inBorder && edges.contains(name):
                    edge = (String(tag.name), tag.attr("style") ?? "none", nil)
                case "color" where edge != nil: edge!.color = color(tag)
                case "xf" where section == "cellXfs":
                    xf = (tag.attr("numFmtId").flatMap { Int($0) } ?? 0, tag.attr("fontId").flatMap { Int($0) } ?? 0,
                          tag.attr("fillId").flatMap { Int($0) } ?? 0, tag.attr("borderId").flatMap { Int($0) } ?? 0,
                          XlsAlignment(), true, false)
                case "alignment" where xf != nil:
                    var a = XlsAlignment()
                    a.horizontal = tag.attr("horizontal").flatMap { $0 == "general" ? nil : $0 }
                    a.vertical = tag.attr("vertical").flatMap { $0 == "bottom" ? nil : $0 }
                    a.wrapText = Parts.flag(tag.attr("wrapText"))
                    a.shrinkToFit = Parts.flag(tag.attr("shrinkToFit"))
                    a.indent = tag.attr("indent").flatMap { Int($0) } ?? 0
                    a.rotation = tag.attr("textRotation").flatMap { Int($0) } ?? 0
                    xf!.alignment = a
                case "protection" where xf != nil:
                    xf!.locked = Parts.flag(tag.attr("locked"), default: true)
                    xf!.hidden = Parts.flag(tag.attr("hidden"))
                default:
                    if font != nil { fontProperty(tag, &font!) }
                }
            case .end(let name):
                switch name {
                case "font" where font != nil: styles.fonts.append(font!); font = nil
                case "fill" where fill != nil:
                    styles.fills.append(XlsFill(pattern: fill!.pattern, foreground: fill!.fg, background: fill!.bg)); fill = nil
                case let closing where edge != nil && edge!.name == closing:
                    if edge!.style != "none" { border[edge!.name] = XlsBorder.Edge(style: edge!.style, color: edge!.color) }
                    edge = nil
                case "border" where inBorder:
                    styles.borders.append(XlsBorder(left: border["left"] ?? border["start"], right: border["right"] ?? border["end"],
                                                    top: border["top"], bottom: border["bottom"], diagonal: border["diagonal"],
                                                    diagonalUp: diagonals.up, diagonalDown: diagonals.down))
                    inBorder = false
                case "xf" where xf != nil:
                    let x = xf!
                    styles.cellFormats.append(XlsCellFormat(numberFormatID: x.numFmt, fontID: x.font, fillID: x.fill,
                                                            borderID: x.border, alignment: x.alignment, locked: x.locked,
                                                            hidden: x.hidden))
                    xf = nil
                case section: section = ""
                default: break
                }
            case .text: break
            }
        }
        return styles
    }

    /// One of a font's properties (`<b/>`, `<sz val="11"/>`…), in a style's font or a run's.
    static func fontProperty(_ tag: XMLScanner.Tag, _ font: inout XlsFont) {
        let on = Parts.flag(tag.attr("val"), default: true)
        switch tag.name {
        case "name", "rFont": font.name = tag.attr("val")
        case "sz": font.size = tag.attr("val").flatMap { Double($0) }
        case "b": font.bold = on
        case "i": font.italic = on
        case "strike": font.strike = on
        case "u": font.underline = tag.attr("val") ?? "single"; if font.underline == "none" { font.underline = nil }
        case "vertAlign": font.verticalAlign = tag.attr("val").flatMap { $0 == "baseline" ? nil : $0 }
        case "color": font.color = color(tag)
        default: break
        }
    }

    static func color(_ tag: XMLScanner.Tag) -> XlsColor {
        var color = XlsColor()
        color.argb = tag.attr("rgb").flatMap { UInt32($0.suffix(8), radix: 16) }
        color.theme = tag.attr("theme").flatMap { Int($0) }
        color.indexed = tag.attr("indexed").flatMap { Int($0) }
        color.tint = tag.attr("tint").flatMap { Double($0) } ?? 0
        color.automatic = Parts.flag(tag.attr("auto"))
        return color
    }
}

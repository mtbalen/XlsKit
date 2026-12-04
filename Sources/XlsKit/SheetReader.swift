import Foundation

enum SheetReader {
    /// Reads the sheet's part into `sheet`; or, given `each`, hands it each row as it's read and keeps none, stopping
    /// when `each` returns false (the sheet's comments, links and tables then aren't read).
    static func load(_ sheet: inout XlsSheet, budget: inout Int, each: ((XlsRow) throws -> Bool)? = nil) throws {
        let book = sheet.book
        guard let data = try book.zip.read(sheet.part, budget: &budget) else {
            sheet.isLoaded = true
            return
        }
        var scanner = try XMLScanner(data)
        var rows: [XlsRow] = []
        var inOrder = true

        // The row being read.
        var rowIndex = -1
        var rowAttributes: (height: Double?, hidden: Bool, outline: Int, style: Int?, custom: Bool)?
        var cells: [XlsCell] = []
        // The cell being read.
        var cellOpen = false
        var reference = XlsCellReference(row: 0, column: 0)
        var cellValid = true
        var style = 0
        var type = "n"
        var valueText: String?
        var inlineText: (String, XlsRichText?)?
        var formulaText: String?
        var formulaAttributes: XMLScanner.Tag?
        var reading: Substring?     // "v" or "f" while their text is read
        var masters: [String: (text: String, anchor: XlsCellReference)] = [:]
        var column = -1

        var sawView = false
        var inFirstView = false
        var rawLinks: [XMLScanner.Tag] = []

        scan: while let event = try scanner.next() {
            switch event {
            case .start(let tag):
                switch tag.name {
                case "row":
                    let given = tag.attr("r").flatMap { Int($0) }.map { $0 - 1 }
                    rowIndex = given ?? (rowIndex + 1)
                    column = -1
                    cells = []
                    let customStyle = Parts.flag(tag.attr("customFormat"))
                    rowAttributes = (Parts.flag(tag.attr("customHeight")) || tag.attr("ht") != nil ? tag.attr("ht").flatMap { Double($0) } : nil,
                                     Parts.flag(tag.attr("hidden")), tag.attr("outlineLevel").flatMap { Int($0) } ?? 0,
                                     customStyle ? tag.attr("s").flatMap { Int($0) } : nil,
                                     Parts.flag(tag.attr("customHeight")))
                case "c":
                    cellOpen = true
                    // A reference off the sheet is passed over; one that isn't a reference at all (`r="B"`, as Apache
                    // POI's invalid_cell_reference.xlsx has it) is placed as if there were none: after the last.
                    let r = tag.attr("r")
                    if let r, let parsed = XlsCellReference(r) {
                        reference = parsed; cellValid = true
                    } else if let r, r.contains(where: \.isNumber) {
                        cellValid = false
                    } else {
                        reference = XlsCellReference(row: max(rowIndex, 0), column: column + 1)
                        cellValid = rowIndex >= 0 && column + 1 < XlsCellReference.maxColumns
                    }
                    column = reference.column
                    style = tag.attr("s").flatMap { Int($0) } ?? 0
                    type = tag.attr("t") ?? "n"
                    valueText = nil; inlineText = nil; formulaText = nil; formulaAttributes = nil; reading = nil
                case "v" where cellOpen: reading = "v"; valueText = ""
                case "f" where cellOpen: reading = "f"; formulaText = ""; formulaAttributes = tag
                case "is" where cellOpen: inlineText = try RichTextReader.read(&scanner, until: "is")
                case "tabColor": sheet.tabColor = StylesReader.color(tag)
                case "dimension": sheet.dimension = tag.attr("ref").flatMap { XlsRange($0) }
                case "sheetView":
                    inFirstView = !sawView
                    if !sawView { sheet.showsGridLines = Parts.flag(tag.attr("showGridLines"), default: true) }
                    sawView = true
                case "pane" where inFirstView:
                    if let state = tag.attr("state"), state.hasPrefix("frozen") {
                        sheet.frozenColumns = tag.attr("xSplit").flatMap { Double($0) }.map { Int($0) } ?? 0
                        sheet.frozenRows = tag.attr("ySplit").flatMap { Double($0) }.map { Int($0) } ?? 0
                    }
                case "sheetFormatPr":
                    sheet.defaultRowHeight = tag.attr("defaultRowHeight").flatMap { Double($0) }
                    sheet.defaultColumnWidth = tag.attr("defaultColWidth").flatMap { Double($0) }
                    sheet.defaultRowHeightIsCustom = Parts.flag(tag.attr("customHeight"))
                    sheet.baseColumnWidth = tag.attr("baseColWidth").flatMap { Int($0) }.map { min(max($0, 0), 255) }
                case "col":
                    if let min = tag.attr("min").flatMap({ Int($0) }), let max = tag.attr("max").flatMap({ Int($0) }),
                       min >= 1, min <= max, max <= XlsCellReference.maxColumns {
                        sheet.columns.append(XlsColumnFormat(
                            columns: (min - 1)...(max - 1), width: tag.attr("width").flatMap { Double($0) },
                            hidden: Parts.flag(tag.attr("hidden")), outlineLevel: tag.attr("outlineLevel").flatMap { Int($0) } ?? 0,
                            style: tag.attr("style").flatMap { Int($0) }))
                    }
                case "mergeCell":
                    if let range = tag.attr("ref").flatMap({ XlsRange($0) }) { sheet.mergedCells.append(range) }
                case "hyperlink":
                    rawLinks.append(tag)
                default: break
                }
            case .text(let text):
                if reading == "v" { valueText = (valueText ?? "") + text } else if reading == "f" { formulaText = (formulaText ?? "") + text }
            case .end(let name):
                switch name {
                case "v", "f": reading = nil
                case "sheetView": inFirstView = false
                case "c":
                    cellOpen = false
                    guard cellValid, rowIndex >= 0, rowIndex < XlsCellReference.maxRows else { continue }
                    let value = cellValue(type: type, value: valueText, inline: inlineText, book: book)
                    // A shared string is held once however many cells show it, but each is text to write out: counted
                    // against the reading's budget, a file pointing 12,000 cells at a string of a megabyte is refused.
                    if type == "s", case .text(let text) = value {
                        budget -= text.utf8.count
                        if budget < 0 { throw ZipFile.Failure.tooBig }
                    }
                    let formula = makeFormula(formulaText, formulaAttributes, at: reference, masters: &masters)
                    var rich: XlsRichText?
                    if type == "s", let index = valueText.flatMap({ Int($0.trimmingCharacters(in: .whitespaces)) }) {
                        rich = book.richStrings[index]
                    } else if type == "inlineStr" {
                        rich = inlineText?.1
                    }
                    // A cell's row is the row it's in, whatever its reference says.
                    let cellReference = XlsCellReference(row: rowIndex, column: reference.column)
                    cells.append(XlsCell(reference: cellReference, value: value, formula: formula, style: style, richText: rich))
                case "row":
                    guard rowIndex >= 0, rowIndex < XlsCellReference.maxRows else { continue }
                    if !cells.isEmpty, zip(cells, cells.dropFirst()).contains(where: { $0.reference.column >= $1.reference.column }) {
                        // Out of order or repeated: in order, the last of each column kept.
                        var byColumn: [Int: XlsCell] = [:]
                        // Two cells at one place: the first, as Excel takes it.
                        for cell in cells where byColumn[cell.reference.column] == nil { byColumn[cell.reference.column] = cell }
                        cells = byColumn.keys.sorted().map { byColumn[$0]! }
                    }
                    let attributes = rowAttributes ?? (nil, false, 0, nil, false)
                    let row = XlsRow(index: rowIndex, cells: cells, height: attributes.height, customHeight: attributes.custom,
                                     hidden: attributes.hidden, outlineLevel: attributes.outline, style: attributes.style)
                    cells = []
                    rowAttributes = nil
                    if let each {
                        if try !each(row) { break scan }
                        continue
                    }
                    if let last = rows.last, last.index >= rowIndex { inOrder = false }
                    rows.append(row)
                default: break
                }
            }
        }
        if each != nil { return }
        if !inOrder {
            var byIndex: [Int: XlsRow] = [:]
            for row in rows {
                if var existing = byIndex[row.index] {
                    var merged: [Int: XlsCell] = Dictionary(existing.cells.map { ($0.reference.column, $0) }, uniquingKeysWith: { $1 })
                    for cell in row.cells { merged[cell.reference.column] = cell }
                    existing.cells = merged.keys.sorted().map { merged[$0]! }
                    byIndex[row.index] = existing
                } else {
                    byIndex[row.index] = row
                }
            }
            rows = byIndex.keys.sorted().map { byIndex[$0]! }
        }
        sheet.rows = rows

        for tag in rawLinks {
            guard let range = tag.attr("ref").flatMap({ XlsRange($0) }) else { continue }
            let target = tag.prefixedAttr("id").flatMap { sheet.relationships[$0] }.flatMap { $0.external ? $0.target : nil }
            sheet.hyperlinks.append(XlsHyperlink(range: range, target: target, location: tag.attr("location"),
                                                 display: tag.attr("display"), tooltip: tag.attr("tooltip")))
        }

        let related = sheet.relationships.values.filter { !$0.external }.sorted { $0.target < $1.target }
        var threaded: [XlsComment] = []
        var notes: [XlsComment] = []
        for relationship in related {
            let kind = relationship.type.split(separator: "/").last ?? ""
            guard ["comments", "threadedComment", "table"].contains(kind),
                  let part = try book.zip.read(relationship.target, budget: &budget) else { continue }
            switch kind {
            case "comments": notes += try readNotes(part)
            case "threadedComment": threaded += try readThreaded(part, persons: book.persons)
            default: if let table = try readTable(part) { sheet.tables.append(table) }
            }
        }
        // Excel writes a note beside each threaded comment, for versions without threads: the thread is the comment.
        let threadedCells = Set(threaded.map(\.reference))
        sheet.comments = (threaded + notes.filter { !threadedCells.contains($0.reference) }).sorted { $0.reference < $1.reference }
        sheet.isLoaded = true
    }

    static func cellValue(type: String, value: String?, inline: (String, XlsRichText?)?, book: Book) -> XlsValue {
        switch type {
        case "s":
            guard let index = value.flatMap({ Int($0.trimmingCharacters(in: .whitespaces)) }),
                  book.sharedStrings.indices.contains(index) else { return .empty }
            return .text(book.sharedStrings[index])
        case "inlineStr":
            if let inline { return .text(inline.0) }
            return value.map { .text(unescapeXString($0)) } ?? .empty
        case "str": return .text(unescapeXString(value ?? ""))
        case "b": return value.map { .bool($0.trimmingCharacters(in: .whitespaces) == "1" || $0.lowercased() == "true") } ?? .empty
        case "e": return value.map { .error($0) } ?? .empty
        case "d":
            guard let value, let serial = isoSerial(value, date1904: book.date1904) else { return .empty }
            return .number(serial)
        default:
            guard let value else { return .empty }
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { return .empty }
            return Double(trimmed).map { .number($0) } ?? .text(value)
        }
    }

    /// An ISO 8601 date and time (`2024-05-01`, `2024-05-01T10:30:00.5Z`, `T10:30:00`, or a time alone, `10:30:00`)
    /// as a serial.
    static func isoSerial(_ text: String, date1904: Bool) -> Double? {
        var parts = text.split(separator: "T", maxSplits: 1, omittingEmptySubsequences: false)
        if parts.count == 1, text.contains(":") { parts = ["", parts[0]] }
        var days = 0.0
        if let datePart = parts.first, !datePart.isEmpty {
            let ymd = datePart.split(separator: "-").compactMap { Int($0) }
            guard ymd.count == 3, (1...12).contains(ymd[1]), (1...31).contains(ymd[2]) else { return nil }
            let unix = Double(daysFromCivil(ymd[0], ymd[1], ymd[2]))
            days = date1904 ? unix + 24107 : unix + 25569
            if !date1904, days < 61 { days -= 1 }
        }
        if parts.count == 2 {
            let time = parts[1].prefix { $0.isNumber || $0 == ":" || $0 == "." }
            let hms = time.split(separator: ":").map { Double($0) ?? 0 }
            let seconds = (hms.first ?? 0) * 3600 + (hms.count > 1 ? hms[1] * 60 : 0) + (hms.count > 2 ? hms[2] : 0)
            days += seconds / 86400
        }
        return days
    }

    static func daysFromCivil(_ y0: Int, _ m: Int, _ d: Int) -> Int {
        let y = m <= 2 ? y0 - 1 : y0
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (m > 2 ? m - 3 : m + 9) + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    static func makeFormula(_ text: String?, _ tag: XMLScanner.Tag?, at reference: XlsCellReference,
                            masters: inout [String: (text: String, anchor: XlsCellReference)]) -> XlsFormula? {
        guard let tag else { return nil }
        let text = unescapeXString(text ?? "")
        switch tag.attr("t") {
        case "shared":
            guard let index = tag.attr("si") else { return text.isEmpty ? nil : XlsFormula(text: text, kind: .normal) }
            if !text.isEmpty {
                masters[index] = (text, reference)
                return XlsFormula(text: text, kind: .shared)
            }
            guard let master = masters[index] else { return nil }
            let moved = FormulaShift.shift(master.text, rows: reference.row - master.anchor.row,
                                           columns: reference.column - master.anchor.column)
            return XlsFormula(text: moved, kind: .shared)
        case "array":
            let range = tag.attr("ref").flatMap { XlsRange($0) } ?? XlsRange(first: reference, last: reference)
            return XlsFormula(text: text, kind: .array(range))
        case "dataTable":
            let range = tag.attr("ref").flatMap { XlsRange($0) } ?? XlsRange(first: reference, last: reference)
            let r1 = tag.attr("r1") ?? "", r2 = tag.attr("r2") ?? ""
            let arguments = Parts.flag(tag.attr("dt2D")) ? "\(r1),\(r2)" : Parts.flag(tag.attr("dtr")) ? "\(r1)," : ",\(r1)"
            return XlsFormula(text: "TABLE(\(arguments))", kind: .dataTable(range))
        default:
            return text.isEmpty ? nil : XlsFormula(text: text, kind: .normal)
        }
    }

    static func readNotes(_ data: Data) throws -> [XlsComment] {
        var scanner = try XMLScanner(data)
        var authors: [String] = []
        var inAuthor = false
        var author = ""
        var out: [XlsComment] = []
        var open: (XlsCellReference, Int)?
        while let event = try scanner.next() {
            switch event {
            case .start(let tag):
                switch tag.name {
                case "author": inAuthor = true; author = ""
                case "comment":
                    open = tag.attr("ref").flatMap { XlsRange($0)?.first }.map { ($0, tag.attr("authorId").flatMap { Int($0) } ?? -1) }
                case "text" where open != nil:
                    let (text, _) = try RichTextReader.read(&scanner, until: "text")
                    let (reference, authorID) = open!
                    out.append(XlsComment(reference: reference, author: authors.indices.contains(authorID) ? authors[authorID] : nil,
                                          text: text, date: nil, threaded: false, resolved: false, replies: []))
                    open = nil
                default: break
                }
            case .text(let text): if inAuthor { author += text }
            case .end(let name): if name == "author" { authors.append(author); inAuthor = false }
            }
        }
        return out
    }

    static func readThreaded(_ data: Data, persons: [String: String]) throws -> [XlsComment] {
        var scanner = try XMLScanner(data)
        struct Raw { let tag: XMLScanner.Tag; var text: String }
        var raws: [Raw] = []
        var inText = false
        while let event = try scanner.next() {
            switch event {
            case .start(let tag):
                if tag.name == "threadedComment" { raws.append(Raw(tag: tag, text: "")) }
                if tag.name == "text", !raws.isEmpty { inText = true }
            case .text(let text): if inText { raws[raws.count - 1].text += text }
            case .end(let name): if name == "text" { inText = false }
            }
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        func date(_ text: String?) -> Date? {
            guard let text else { return nil }
            // Excel writes them with hundredths and without a zone ("2024-05-01T10:30:12.34"): UTC.
            let zoned = text.hasSuffix("Z") || text.contains("+") ? text : text + "Z"
            return formatter.date(from: zoned) ?? plain.date(from: zoned)
        }
        var threads: [XlsComment] = []
        var position: [String: Int] = [:]
        for raw in raws {
            guard let reference = raw.tag.attr("ref").flatMap({ XlsRange($0)?.first }) else { continue }
            let comment = XlsComment(reference: reference, author: raw.tag.attr("personId").flatMap { persons[$0] },
                                     text: unescapeXString(raw.text), date: date(raw.tag.attr("dT")), threaded: true,
                                     resolved: Parts.flag(raw.tag.attr("done")), replies: [])
            if let parent = raw.tag.attr("parentId"), let at = position[parent] {
                threads[at].replies.append(comment)
            } else {
                if let id = raw.tag.attr("id") { position[id] = threads.count }
                threads.append(comment)
            }
        }
        return threads
    }

    static func readTable(_ data: Data) throws -> XlsTable? {
        var scanner = try XMLScanner(data)
        var table: XMLScanner.Tag?
        var columns: [String] = []
        while let event = try scanner.next() {
            guard case .start(let tag) = event else { continue }
            if tag.name == "table", table == nil { table = tag }
            if tag.name == "tableColumn" { columns.append(unescapeXString(tag.attr("name") ?? "")) }
        }
        guard let table, let range = table.attr("ref").flatMap({ XlsRange($0) }) else { return nil }
        return XlsTable(name: table.attr("name") ?? "", displayName: table.attr("displayName") ?? table.attr("name") ?? "",
                        range: range, columnNames: columns, headerRowCount: table.attr("headerRowCount").flatMap { Int($0) } ?? 1,
                        totalsRowCount: table.attr("totalsRowCount").flatMap { Int($0) } ?? 0)
    }
}

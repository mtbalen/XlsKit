import Foundation

extension XlsSheet {
    /// The format code a cell is shown with, built-in ones that follow the computer's settings as `options` has them.
    public func numberFormat(of cell: XlsCell, options: XlsDisplayOptions = .init()) -> String {
        let styles = book.styles
        let id = styles.cellFormats.indices.contains(cell.style) ? styles.cellFormats[cell.style].numberFormatID : 0
        // Built-in ids are Excel's whatever the file says they are (some writers list them), shown as `options` has.
        if let code = XlsNumberFormat.code(forID: id, options: options) { return code }
        return styles.numberFormats[id] ?? "General"
    }

    /// The cell as Excel shows it: its value in its number format ("1,234.50", "3 May 2024", "12%", "TRUE").
    /// Text wider than its column isn't cut, and a number too wide isn't shown as "####".
    public func text(of cell: XlsCell, options: XlsDisplayOptions = .init()) -> String {
        var formats: [Int: Parsed] = [:]
        return text(of: cell, options: options, formats: &formats)
    }

    /// The same, with the formats parsed so far by style, for many cells at once.
    func text(of cell: XlsCell, options: XlsDisplayOptions, formats: inout [Int: Parsed]) -> String {
        Parsed.unmarked(shown(of: cell, options: options, formats: &formats).text)
    }

    /// What a cell's format makes of it for drawing: the text with `Parsed.fillMark` where a fill goes, the
    /// character the fill repeats, and the colour the format gives (`[Red]`).
    struct Shown { var text: String; var fill: Character?; var color: UInt32? }

    func shown(of cell: XlsCell, options: XlsDisplayOptions, formats: inout [Int: Parsed]) -> Shown {
        switch cell.value {
        case .empty: return Shown(text: "")
        case .bool(let flag): return Shown(text: flag ? "TRUE" : "FALSE")
        case .error(let error): return Shown(text: error)
        case .text(let text) where cell.style == 0: return Shown(text: text)
        default: break
        }
        let parsed: Parsed
        if let known = formats[cell.style] { parsed = known } else {
            parsed = Parsed.of(XlsNumberFormat.resolve(numberFormat(of: cell, options: options), options))
            formats[cell.style] = parsed
        }
        let made: (text: String, section: Parsed.Section?)
        switch cell.value {
        case .text(let text): made = parsed.marked(text)
        case .number(let number): made = parsed.marked(number, date1904: book.date1904, room: options.generalCharacters)
        default: return Shown(text: "")
        }
        return Shown(text: made.text, fill: made.text.contains(Parsed.fillMark) ? made.section?.fill : nil,
                     color: made.section?.color)
    }

    /// The text of the cell at a place, "" where there's none.
    public func text(at reference: XlsCellReference, options: XlsDisplayOptions = .init()) -> String {
        cell(at: reference).map { text(of: $0, options: options) } ?? ""
    }

    /// A number shown as a date or time, as a `Date` in UTC (Excel's dates have no time zone); nil for anything else.
    public func date(of cell: XlsCell) -> Date? {
        guard case .number(let serial) = cell.value, XlsNumberFormat.isDate(numberFormat(of: cell)) else { return nil }
        return XlsNumberFormat.date(fromSerial: serial, date1904: book.date1904)
    }

    /// The most places `grid` and `csv` give by default: a block of ten million cells is some hundreds of megabytes
    /// as text, and a sheet with one value in A1 and one in XFD1048576 has a used range of 17 billion.
    public static let defaultPlaceLimit = 10_000_000

    /// The cells' text in rows and columns, every place in the block filled ("" for none): the used range by default.
    /// Throws `XlsError.tooLarge` for a block of more than `limit` places.
    public func grid(_ range: XlsRange? = nil, options: XlsDisplayOptions = .init(),
                     limit: Int = defaultPlaceLimit) throws -> [[String]] {
        guard let range = range ?? usedRange else { return [] }
        let places = range.rows.count.multipliedReportingOverflow(by: range.columns.count)
        guard !places.overflow, places.partialValue <= limit else {
            throw XlsError.tooLarge(places: places.overflow ? Int.max : places.partialValue, limit: limit)
        }
        let width = range.columns.count
        var out: [[String]] = []
        out.reserveCapacity(range.rows.count)
        var formats: [Int: Parsed] = [:]
        var next = rows.firstIndex { $0.index >= range.first.row } ?? rows.count
        for r in range.rows {
            var line = [String](repeating: "", count: width)
            if next < rows.count, rows[next].index == r {
                for cell in rows[next].cells where range.columns.contains(cell.reference.column) {
                    line[cell.reference.column - range.first.column] = text(of: cell, options: options, formats: &formats)
                }
                next += 1
            }
            out.append(line)
        }
        return out
    }

    /// The sheet as CSV (RFC 4180, lines ended "\r\n"), each cell as Excel shows it, as Excel saves CSV.
    /// Throws `XlsError.tooLarge` for a block of more than `limit` places.
    public func csv(_ range: XlsRange? = nil, separator: Character = ",", options: XlsDisplayOptions = .init(),
                    limit: Int = defaultPlaceLimit) throws -> String {
        try grid(range, options: options, limit: limit).map { line in
            line.map { field in
                guard field.contains(separator) || field.contains("\"") || field.contains("\n") || field.contains("\r") else {
                    return field
                }
                return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }.joined(separator: String(separator))
        }.map { $0 + "\r\n" }.joined()
    }
}

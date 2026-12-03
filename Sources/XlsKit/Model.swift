import Foundation

public enum XlsError: Error, LocalizedError, Equatable {
    /// Not a workbook, or one that can't be read; the reason in plain words.
    case unreadable(String)
    /// A block asked for as text (`grid`, `csv`) with more places than the limit given.
    case tooLarge(places: Int, limit: Int)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let why): "This workbook can't be read: \(why)."
        case .tooLarge(let places, let limit):
            "This block has \(places.formatted()) cells, more than the \(limit.formatted()) asked for at most."
        }
    }
}

/// A workbook as a .xlsx holds it: its sheets in tab order, the names it defines and its styles.
public struct XlsWorkbook: Sendable {
    public internal(set) var sheets: [XlsSheet]
    public internal(set) var definedNames: [XlsDefinedName]
    public var styles: XlsStyles { book.styles }
    /// Dates counted from 1904 (Excel for the Mac before 2011), not 1900.
    public var date1904: Bool { book.date1904 }
    /// The sheet shown when the workbook is opened, as an index into `sheets`.
    public internal(set) var activeSheet: Int
    /// The theme's twelve colours (dark 1, light 1, dark 2, light 2, accents 1 to 6, hyperlink, followed hyperlink)
    /// as RGB, when the workbook has a theme.
    public var themeColors: [UInt32] { book.themeColors }
    /// Every part's bytes as they were: write it again with `zip.rewritten(replacing:)` to change some.
    public var zip: ZipFile { book.zip }
    let book: Book

    public func sheet(named name: String) -> XlsSheet? {
        sheets.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// A colour as RGB: theme colours with their tint applied, indexed ones from Excel's palette. Nil for
    /// automatic, or a theme colour the workbook doesn't have.
    public func rgb(_ color: XlsColor) -> UInt32? {
        XlsColor.resolve(color, theme: book.themeColors)
    }
}

/// What every sheet of one reading shares: the zip, shared strings and styles. Never changed once made.
final class Book: Sendable {
    let zip: ZipFile
    let sharedStrings: [String]
    /// The shared strings that have formatting of their own, by index.
    let richStrings: [Int: XlsRichText]
    let styles: XlsStyles
    let date1904: Bool
    let themeColors: [UInt32]
    /// Comment authors from the persons part, by id, for threaded comments.
    let persons: [String: String]

    init(zip: ZipFile, sharedStrings: [String], richStrings: [Int: XlsRichText], styles: XlsStyles,
         date1904: Bool, themeColors: [UInt32], persons: [String: String]) {
        self.zip = zip
        self.sharedStrings = sharedStrings
        self.richStrings = richStrings
        self.styles = styles
        self.date1904 = date1904
        self.themeColors = themeColors
        self.persons = persons
    }
}

public struct XlsDefinedName: Hashable, Sendable {
    /// As the workbook names it; Excel's own (print areas, titles, filters) start "_xlnm.".
    public let name: String
    /// What it refers to, as a formula without its "=" (`Sheet1!$A$1:$C$9`).
    public let formula: String
    /// The sheet it belongs to, as an index into `sheets`, when it isn't the whole workbook's.
    public let sheet: Int?
    public let hidden: Bool
}

public struct XlsSheet: Sendable {
    public enum State: String, Sendable { case visible, hidden, veryHidden }
    public enum Kind: String, Sendable { case worksheet, chartsheet, dialogsheet, macrosheet }

    public let name: String
    public let state: State
    public let kind: Kind
    /// Its part in the zip ("xl/worksheets/sheet1.xml").
    public let part: String
    /// Whether the sheet's own part has been read: false for sheets read `.onDemand` until `loaded()`.
    public internal(set) var isLoaded = false

    /// The rows that hold cells or have a height, hidden state or style of their own, in order.
    public internal(set) var rows: [XlsRow] = []
    /// Columns given a width, style or hidden state, each a run of columns alike.
    public internal(set) var columns: [XlsColumnFormat] = []
    public internal(set) var mergedCells: [XlsRange] = []
    /// The block the sheet says it uses (`<dimension>`), which writers don't always keep right.
    public internal(set) var dimension: XlsRange?
    /// Rows and columns frozen at the top and left, when panes are frozen.
    public internal(set) var frozenRows = 0
    public internal(set) var frozenColumns = 0
    public internal(set) var showsGridLines = true
    public internal(set) var tabColor: XlsColor?
    public internal(set) var defaultRowHeight: Double?
    /// Whether every row without a height of its own has `defaultRowHeight`, not a height fitted to its text.
    public internal(set) var defaultRowHeightIsCustom = false
    public internal(set) var defaultColumnWidth: Double?
    /// Characters of the Normal font's widest digit a column holds by default, without its padding
    /// (`baseColWidth`), when the sheet says.
    public internal(set) var baseColumnWidth: Int?
    public internal(set) var hyperlinks: [XlsHyperlink] = []
    /// Notes and threaded comments, each thread once with its replies.
    public internal(set) var comments: [XlsComment] = []
    public internal(set) var tables: [XlsTable] = []

    let book: Book
    /// Relationships of the sheet's part, for loading later.
    let relationships: [String: Relationship]

    /// Every cell, row by row.
    public var cells: some Sequence<XlsCell> { rows.lazy.flatMap(\.cells) }

    public func cell(at reference: XlsCellReference) -> XlsCell? {
        guard let r = Self.search(rows, reference.row, \.index), let c = Self.search(rows[r].cells, reference.column, \.reference.column)
        else { return nil }
        return rows[r].cells[c]
    }

    /// The cell at an A1 reference ("B7"), if it's in the file.
    public subscript(_ reference: String) -> XlsCell? {
        XlsCellReference(reference).flatMap(cell(at:))
    }

    public func row(_ index: Int) -> XlsRow? {
        Self.search(rows, index, \.index).map { rows[$0] }
    }

    static func search<T>(_ items: [T], _ target: Int, _ key: KeyPath<T, Int>) -> Int? {
        var low = 0, high = items.count - 1
        while low <= high {
            let mid = (low + high) / 2
            let value = items[mid][keyPath: key]
            if value == target { return mid }
            if value < target { low = mid + 1 } else { high = mid - 1 }
        }
        return nil
    }

    /// The block from A1 to the last row and column holding a value (not only a style); nil for an empty sheet.
    public var usedRange: XlsRange? {
        var lastRow = -1, lastColumn = -1
        for row in rows {
            for cell in row.cells where cell.value != .empty || cell.formula != nil {
                lastRow = max(lastRow, row.index)
                lastColumn = max(lastColumn, cell.reference.column)
            }
        }
        guard lastRow >= 0 else { return nil }
        return XlsRange(first: XlsCellReference(row: 0, column: 0), last: XlsCellReference(row: lastRow, column: lastColumn))
    }

    /// The merged block a cell is part of, if any.
    public func mergedRange(containing reference: XlsCellReference) -> XlsRange? {
        mergedCells.first { $0.contains(reference) }
    }

    public func comment(at reference: XlsCellReference) -> XlsComment? {
        comments.first { $0.reference == reference }
    }

    public func hyperlink(at reference: XlsCellReference) -> XlsHyperlink? {
        hyperlinks.first { $0.range.contains(reference) }
    }
}

public struct XlsRow: Sendable {
    /// Counted from 0.
    public let index: Int
    /// Its cells in column order.
    public internal(set) var cells: [XlsCell]
    /// In points, when the row has a height of its own.
    public let height: Double?
    /// Whether the height was set by hand (`customHeight`): Excel for the Mac fits every other row to its text again
    /// when it opens the file.
    public var customHeight = false
    public let hidden: Bool
    public let outlineLevel: Int
    /// A style for the row's empty cells, as an index into `styles.cellFormats`.
    public let style: Int?
}

public struct XlsColumnFormat: Hashable, Sendable {
    /// The columns it's for, counted from 0.
    public let columns: ClosedRange<Int>
    /// In characters of the workbook's default font, as Excel gives it.
    public let width: Double?
    public let hidden: Bool
    public let outlineLevel: Int
    public let style: Int?
}

public struct XlsCell: Sendable {
    public let reference: XlsCellReference
    /// What it holds: for a formula, the result Excel last worked out.
    public let value: XlsValue
    public let formula: XlsFormula?
    /// Its style, as an index into `styles.cellFormats`.
    public let style: Int
    /// The text's formatting, when it has runs of its own (bold here, red there).
    public let richText: XlsRichText?
}

public enum XlsValue: Hashable, Sendable {
    /// A cell with a style and no value.
    case empty
    /// Numbers, and dates and times as days since the workbook's epoch: which is which is in the cell's format.
    case number(Double)
    case text(String)
    case bool(Bool)
    /// "#DIV/0!", "#N/A" and the rest.
    case error(String)

    public var number: Double? { if case .number(let value) = self { value } else { nil } }
    public var string: String? { if case .text(let value) = self { value } else { nil } }
}

public struct XlsFormula: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case normal
        /// One of a block filled from one formula, its references moved for this cell as Excel moves them.
        case shared
        /// An array formula (Ctrl-Shift-Enter, or a dynamic array) spilling over this block.
        case array(XlsRange)
        /// A what-if data table over this block; its text is the TABLE() arguments.
        case dataTable(XlsRange)
    }

    /// As Excel writes it in the file, without the "=": function names in English, separators ",".
    public let text: String
    public let kind: Kind
}

/// Text with runs of formatting: a cell's, a comment's.
public struct XlsRichText: Hashable, Sendable {
    public let runs: [XlsTextRun]
    public var text: String { runs.map(\.text).joined() }
}

public struct XlsTextRun: Hashable, Sendable {
    public let text: String
    /// The run's own font, or nil for the cell's.
    public let font: XlsFont?
}

public struct XlsHyperlink: Hashable, Sendable {
    public let range: XlsRange
    /// A web or file address, for a link that leaves the workbook.
    public let target: String?
    /// A place in the workbook (`Sheet2!A1`, a defined name), or a fragment added to `target`.
    public let location: String?
    public let display: String?
    public let tooltip: String?
}

public struct XlsComment: Hashable, Sendable {
    public let reference: XlsCellReference
    public let author: String?
    public let text: String
    /// When it was written: threaded comments only (notes carry no date).
    public let date: Date?
    /// A threaded comment, not a note.
    public let threaded: Bool
    /// A thread marked resolved.
    public let resolved: Bool
    /// A thread's replies, in order.
    public internal(set) var replies: [XlsComment]
}

/// A table (a list object): a named block with a header row.
public struct XlsTable: Hashable, Sendable {
    public let name: String
    public let displayName: String
    public let range: XlsRange
    public let columnNames: [String]
    public let headerRowCount: Int
    public let totalsRowCount: Int
}

// MARK: Styles

public struct XlsStyles: Sendable {
    /// Number formats the workbook defines, by id; built-in ones (below 164) are `XlsNumberFormat.builtIn`.
    public internal(set) var numberFormats: [Int: String] = [:]
    /// The formats cells point at (`cellXfs`).
    public internal(set) var cellFormats: [XlsCellFormat] = []
    public internal(set) var fonts: [XlsFont] = []
    public internal(set) var fills: [XlsFill] = []
    public internal(set) var borders: [XlsBorder] = []

    /// The format code a style shows its numbers with ("General", "0.00%", "d mmm yyyy").
    public func numberFormat(forStyle style: Int) -> String {
        let id = cellFormats.indices.contains(style) ? cellFormats[style].numberFormatID : 0
        return numberFormats[id] ?? XlsNumberFormat.builtIn[id] ?? "General"
    }

    public func font(forStyle style: Int) -> XlsFont? {
        guard cellFormats.indices.contains(style) else { return fonts.first }
        let index = cellFormats[style].fontID
        return fonts.indices.contains(index) ? fonts[index] : nil
    }

    public func fill(forStyle style: Int) -> XlsFill? {
        guard cellFormats.indices.contains(style) else { return nil }
        let index = cellFormats[style].fillID
        return fills.indices.contains(index) ? fills[index] : nil
    }

    public func border(forStyle style: Int) -> XlsBorder? {
        guard cellFormats.indices.contains(style) else { return nil }
        let index = cellFormats[style].borderID
        return borders.indices.contains(index) ? borders[index] : nil
    }
}

public struct XlsCellFormat: Hashable, Sendable {
    public let numberFormatID: Int
    public let fontID: Int
    public let fillID: Int
    public let borderID: Int
    public let alignment: XlsAlignment
    public let locked: Bool
    public let hidden: Bool
}

public struct XlsAlignment: Hashable, Sendable {
    /// "left", "center", "right", "fill", "justify", "centerContinuous", "distributed"; nil for general.
    public var horizontal: String?
    /// "top", "center", "bottom", "justify", "distributed"; nil for bottom.
    public var vertical: String?
    public var wrapText = false
    public var shrinkToFit = false
    public var indent = 0
    /// Degrees: 0 to 90 up, 91 to 180 down (as 90 less), 255 for letters stacked.
    public var rotation = 0
}

public struct XlsFont: Hashable, Sendable {
    public var name: String?
    /// In points.
    public var size: Double?
    public var bold = false
    public var italic = false
    /// "single", "double", "singleAccounting", "doubleAccounting"; nil when not underlined.
    public var underline: String?
    public var strike = false
    /// "superscript" or "subscript".
    public var verticalAlign: String?
    public var color: XlsColor?
}

public struct XlsFill: Hashable, Sendable {
    /// "none", "solid", "gray125" and the other patterns; nil for a gradient.
    public let pattern: String?
    /// The colour a solid fill shows.
    public let foreground: XlsColor?
    public let background: XlsColor?
}

public struct XlsBorder: Hashable, Sendable {
    public struct Edge: Hashable, Sendable {
        /// "thin", "medium", "thick", "double", "dashed", "dotted", "hair" and the rest.
        public let style: String
        public let color: XlsColor?
    }

    public let left: Edge?
    public let right: Edge?
    public let top: Edge?
    public let bottom: Edge?
    public let diagonal: Edge?
    /// Which ways the diagonal runs: from bottom left to top right, and from top left to bottom right.
    public var diagonalUp = false
    public var diagonalDown = false
}

public struct XlsColor: Hashable, Sendable {
    /// ARGB, when given as such.
    public var argb: UInt32?
    /// One of the theme's colours, by Excel's numbering (0 light 1, 1 dark 1, 2 light 2, 3 dark 2, 4–9 accents).
    public var theme: Int?
    /// One of Excel's 64 palette colours.
    public var indexed: Int?
    /// Lighter (above 0) or darker (below 0), from -1 to 1.
    public var tint: Double = 0
    public var automatic = false
}

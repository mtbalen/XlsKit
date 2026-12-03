import Foundation
import CoreGraphics
import CoreText

/// A sheet laid out as Excel draws it, in points from the top left: column widths and row heights as Excel works them
/// out from the file, each cell's box (a merged block's whole box), its text as its number format shows it, in its
/// font, aligned and wrapped as its style says, text spilling over empty neighbours as Excel's does and numbers too
/// wide shown as "####", fills, borders and gridlines.
///
/// Draw it with `draw(in:)` (CoreGraphics and CoreText, on the Mac and iOS alike), make a picture with `png()`, or
/// an HTML page with `html()`. Fonts are measured with CoreText, so a font the computer lacks is measured as the one
/// that stands in for it.
public struct XlsLayout: Sendable {
    public struct Font: Hashable, Sendable {
        public enum Underline: String, Sendable { case none, single, double }
        public enum Script: String, Sendable { case baseline, superscript, `subscript` }
        public var name: String
        /// In points.
        public var size: Double
        public var bold = false
        public var italic = false
        public var underline = Underline.none
        public var strike = false
        public var script = Script.baseline
        /// RGB.
        public var color: UInt32 = 0
    }

    /// Text in one font.
    public struct Run: Hashable, Sendable {
        public var text: String
        public var font: Font
    }

    /// Where text goes across its box: Excel's General already settled (numbers right, text left, TRUE and errors
    /// centred).
    public enum Horizontal: String, Sendable { case left, center, right, justify, fill }
    public enum Vertical: String, Sendable { case top, center, bottom }

    public struct Cell: Sendable {
        public let reference: XlsCellReference
        /// The cell's box, or its merged block's.
        public let frame: CGRect
        /// Where its text may go: wider than `frame` when text spills over empty cells beside it.
        public let textFrame: CGRect
        /// The text as shown: a number too wide for its column is "####", and a format's fill already spread.
        public let runs: [Run]
        public var text: String { runs.map(\.text).joined() }
        public let horizontal: Horizontal
        public let vertical: Vertical
        public let wraps: Bool
        /// In points, from the side the text is aligned to.
        public let indent: CGFloat
        /// Degrees counterclockwise, -90 to 90; `stacked` for text written down one letter at a time.
        public let rotation: Int
        public let stacked: Bool
        /// Below 1 when the style shrinks text to fit and it's too wide: the font sizes are this much smaller.
        public let scale: CGFloat
        /// The cell's fill as RGB, if it has one.
        public let fill: UInt32?
        /// Whether a note or comment is on the cell (Excel marks it with a red corner).
        public let hasComment: Bool
        /// Where a format's fill is in the text (characters before it, and its length), for HTML to make it flexible.
        var fillAt: (offset: Int, count: Int)? = nil
        /// All the room spilled text could have, to the next cell with a value: for HTML, drawn in fonts unmeasured.
        var room: CGRect? = nil
    }

    /// A line drawn: a border or a gridline.
    public struct Line: Hashable, Sendable {
        public let from: CGPoint
        public let to: CGPoint
        /// Excel's name for the border's style: thin, medium, thick, double, hair, dashed, dotted, dashDot, …
        public let style: String
        public let color: UInt32
        public let width: CGFloat
    }

    /// A column or row: where it starts and its size, 0 when hidden.
    public struct Track: Hashable, Sendable {
        public let index: Int
        public let start: CGFloat
        public let size: CGFloat
    }

    public let range: XlsRange
    public let columns: [Track]
    public let rows: [Track]
    public let size: CGSize
    /// Cells with text, a fill or a comment, row by row.
    public let cells: [Cell]
    public let borders: [Line]
    /// Empty when the sheet hides them.
    public let gridLines: [Line]
    /// Excel's row numbers and column letters, when asked for: their room at the left and top.
    public let headings: CGSize
    /// The sheet's default font, Excel's "Normal".
    public let font: Font

    public static let gridLineColor: UInt32 = 0xD9D9D9
    public static let headingFill: UInt32 = 0xF2F2F2
    public static let headingText: UInt32 = 0x595959
    public static let headingLine: UInt32 = 0xC8C8C8

    /// Lays out `range` of the sheet, or the block holding its values, merges, fills and borders. `headings` leaves
    /// room for row numbers and column letters, drawn as Excel draws them. Throws `XlsError.tooLarge` for a block of
    /// more than `limit` places.
    public init(_ sheet: XlsSheet, range: XlsRange? = nil, options: XlsDisplayOptions = .init(), headings: Bool = false,
                limit: Int = XlsSheet.defaultPlaceLimit) throws {
        let styles = sheet.book.styles
        let theme = sheet.book.themeColors
        let block = range ?? Self.extent(of: sheet)
        let (rowCount, overflowR) = block.rows.count.multipliedReportingOverflow(by: 1)
        let (places, overflow) = rowCount.multipliedReportingOverflow(by: block.columns.count)
        guard !overflow, !overflowR, places <= limit else { throw XlsError.tooLarge(places: overflow ? .max : places, limit: limit) }
        self.range = block

        // Excel's Normal font sets the measure: a column's width counts its widest digit. The digit is measured in the
        // font as it's drawn here, so text keeps its proportion to its column (Excel's own, hinted, is a little
        // narrower), and a font standing in for one the computer lacks widens the columns with it.
        let normal = Self.font(styles.fonts.first, theme: theme, default: Font(name: "Calibri", size: 11))
        font = normal
        var measure = Measure()
        let pixel: CGFloat = 0.75
        let digit = max(1, measure.width("0", normal) / pixel)
        let rowHeight = sheet.defaultRowHeight ?? (normal.size * 15 / 11).rounded(.up)

        // Columns and rows.
        let headingSize = headings
            ? CGSize(width: (CGFloat(String(block.last.row + 1).count) * digit + 10) * pixel, height: CGFloat(rowHeight))
            : .zero
        self.headings = headingSize
        var columnFormat: [Int: XlsColumnFormat] = [:]
        for format in sheet.columns {
            let from = max(format.columns.lowerBound, block.first.column), to = min(format.columns.upperBound, block.last.column)
            if from <= to { for c in from...to { columnFormat[c] = format } }
        }
        let defaultPixels: CGFloat = sheet.defaultColumnWidth.map { Self.pixels(width: $0, digit: digit) }
            ?? ((8 * digit + 5) / 8).rounded(.up) * 8
        var x = headingSize.width
        var columns: [Track] = []
        for c in block.columns {
            let format = columnFormat[c]
            let width: CGFloat = format?.hidden == true ? 0
                : (format?.width.map { Self.pixels(width: $0, digit: digit) } ?? defaultPixels) * pixel
            columns.append(Track(index: c, start: x, size: width))
            x += width
        }
        var y = headingSize.height
        var rows: [Track] = []
        var rowsByIndex: [Int: XlsRow] = [:]
        for row in sheet.rows where block.rows.contains(row.index) { rowsByIndex[row.index] = row }
        for r in block.rows {
            let row = rowsByIndex[r]
            let height: CGFloat = row?.hidden == true ? 0 : CGFloat(row?.height ?? rowHeight)
            rows.append(Track(index: r, start: y, size: height))
            y += height
        }
        self.columns = columns
        self.rows = rows
        size = CGSize(width: x, height: y)

        let top = block.first
        func box(_ r: Int, _ c: Int) -> CGRect {
            let column = columns[c - top.column], row = rows[r - top.row]
            return CGRect(x: column.start, y: row.start, width: column.size, height: row.size)
        }
        func box(_ area: XlsRange) -> CGRect {
            let a = box(max(area.first.row, top.row), max(area.first.column, top.column))
            let b = box(min(area.last.row, block.last.row), min(area.last.column, block.last.column))
            return a.union(b)
        }

        // What's at each place: the cell, its style, its merge.
        func cell(_ r: Int, _ c: Int) -> XlsCell? {
            guard let row = rowsByIndex[r], let at = XlsSheet.search(row.cells, c, \.reference.column) else { return nil }
            return row.cells[at]
        }
        func style(_ r: Int, _ c: Int) -> Int {
            cell(r, c)?.style ?? rowsByIndex[r]?.style ?? columnFormat[c]?.style ?? 0
        }
        var mergeAt: [Int: Int] = [:]                       // place (r * columns + c) → merge index
        let width = block.columns.count
        func key(_ r: Int, _ c: Int) -> Int { (r - top.row) * width + (c - top.column) }
        let merges = sheet.mergedCells.filter { $0.first.row <= block.last.row && $0.last.row >= top.row
            && $0.first.column <= block.last.column && $0.last.column >= top.column }
        for (i, merge) in merges.enumerated() {
            for r in max(merge.first.row, top.row)...min(merge.last.row, block.last.row) {
                for c in max(merge.first.column, top.column)...min(merge.last.column, block.last.column) { mergeAt[key(r, c)] = i }
            }
        }
        func isEmpty(_ r: Int, _ c: Int) -> Bool {
            mergeAt[key(r, c)] == nil && (cell(r, c).map { $0.value == .empty || $0.value == .text("") } ?? true)
        }
        let commented = Set(sheet.comments.map(\.reference))

        var fills: [Int: UInt32] = [:]
        var laid: [Cell] = []
        var spans: [(row: Int, from: Int, to: Int)] = []    // columns text spills across, per row
        var formats: [Int: Parsed] = [:]
        let inset = Self.textInset

        for r in block.rows where rows[r - top.row].size > 0 {
            for c in block.columns {
                let s = style(r, c)
                let merge = mergeAt[key(r, c)].map { merges[$0] }
                // A merged block is its first cell's.
                if let merge, merge.first != XlsCellReference(row: r, column: c) { continue }
                let fill = Self.fill(styles.fill(forStyle: s), theme: theme)
                if let fill {
                    if let merge {
                        for mr in max(merge.first.row, top.row)...min(merge.last.row, block.last.row) {
                            for mc in max(merge.first.column, top.column)...min(merge.last.column, block.last.column) { fills[key(mr, mc)] = fill }
                        }
                    } else { fills[key(r, c)] = fill }
                }
                let here = cell(r, c)
                let frame = merge.map(box) ?? box(r, c)
                let reference = XlsCellReference(row: r, column: c)
                let hasComment = commented.contains(reference)
                guard let here, here.value != .empty || fill != nil || hasComment else {
                    if fill != nil || hasComment {
                        laid.append(Cell(reference: reference, frame: frame, textFrame: frame, runs: [], horizontal: .left,
                                         vertical: .bottom, wraps: false, indent: 0, rotation: 0, stacked: false, scale: 1,
                                         fill: fill, hasComment: hasComment))
                    }
                    continue
                }
                guard frame.width > 0 else { continue }
                let format = styles.cellFormats.indices.contains(s) ? styles.cellFormats[s] : nil
                let alignment = format?.alignment ?? XlsAlignment()
                let cellFont = Self.font(styles.font(forStyle: s), theme: theme, default: normal)

                // The text, General's room set by the column.
                var cellOptions = options
                let room = Int((frame.width / pixel - 5) / digit)
                cellOptions.generalCharacters = min(options.generalCharacters, max(1, room))
                var shown = sheet.shown(of: here, options: cellOptions, formats: &formats)
                var textFont = cellFont
                if let color = shown.color { textFont.color = color }

                let isNumber: Bool
                if case .number = here.value { isNumber = true } else { isNumber = false }
                var horizontal: Horizontal
                switch alignment.horizontal ?? "general" {
                case "left": horizontal = .left
                case "center", "centerContinuous", "distributed": horizontal = .center
                case "right": horizontal = .right
                case "justify": horizontal = .justify
                case "fill": horizontal = .fill
                default:
                    switch here.value {
                    case .number: horizontal = .right
                    case .bool, .error: horizontal = .center
                    default: horizontal = .left
                    }
                }
                let vertical: Vertical = switch alignment.vertical ?? "bottom" {
                case "top": .top
                case "center", "justify", "distributed": .center
                default: .bottom
                }
                let rotation = alignment.rotation == 255 ? 0
                    : alignment.rotation > 90 ? -(alignment.rotation - 90) : alignment.rotation
                let stacked = alignment.rotation == 255
                let wraps = alignment.wrapText || horizontal == .justify || stacked
                let indent = CGFloat(alignment.indent) * digit * pixel
                let room2 = frame.width - 2 * inset - indent

                var runs: [Run]
                var fillAt: (offset: Int, count: Int)?
                var spillRoom: CGRect?
                if let rich = here.richText, shown.fill == nil, Parsed.unmarked(shown.text) == rich.text {
                    runs = rich.runs.map { Run(text: $0.text, font: Self.font($0.font, theme: theme, default: cellFont)) }
                } else {
                    // A fill takes the room the rest leaves.
                    if let character = shown.fill, let mark = shown.text.firstIndex(of: Parsed.fillMark) {
                        let rest = Parsed.unmarked(shown.text)
                        let spare = room2 - measure.width(rest, textFont)
                        let one = measure.width(String(character), textFont)
                        let count = one > 0 && spare > 0 ? min(Int(spare / one), 1000) : 0
                        fillAt = (shown.text.distance(from: shown.text.startIndex, to: mark), count)
                        shown.text = shown.text.replacingOccurrences(of: String(Parsed.fillMark),
                                                                     with: String(repeating: character, count: count))
                        horizontal = .left
                    }
                    runs = [Run(text: Parsed.unmarked(shown.text), font: textFont)]
                }
                if stacked { runs = runs.map { Run(text: $0.text.map(String.init).joined(separator: "\n"), font: $0.font) } }

                var scale: CGFloat = 1
                var textFrame = frame
                if !wraps, rotation == 0 {
                    let wide = runs.reduce(0) { $0 + measure.width($1.text, $1.font) }
                    if alignment.shrinkToFit, wide > room2, wide > 0 {
                        scale = max(0.1, room2 / wide)
                    } else if isNumber, wide > room2 {
                        // Numbers don't spill: as many "#" as fit.
                        let one = measure.width("#", textFont)
                        let count = one > 0 ? max(1, Int((frame.width - 2 * inset) / one)) : 1
                        runs = [Run(text: String(repeating: "#", count: count), font: textFont)]
                        horizontal = .left
                        fillAt = nil
                    } else if !isNumber, merge == nil, horizontal != .fill, wide > room2 {
                        // Text spills over empty neighbours: rightwards from the left, leftwards from the right.
                        let need = wide - room2
                        var rightNeed = horizontal == .right ? 0 : horizontal == .center ? need / 2 : need
                        var leftNeed = horizontal == .right ? need : horizontal == .center ? need / 2 : 0
                        var from = c, to = c
                        while rightNeed > 0, to < block.last.column, isEmpty(r, to + 1) {
                            to += 1; rightNeed -= columns[to - top.column].size
                        }
                        while leftNeed > 0, from > top.column, isEmpty(r, from - 1) {
                            from -= 1; leftNeed -= columns[from - top.column].size
                        }
                        if from != c || to != c {
                            var (first, last) = (from, to)
                            if to > c { while last < block.last.column, isEmpty(r, last + 1) { last += 1 } }
                            if from < c { while first > top.column, isEmpty(r, first - 1) { first -= 1 } }
                            spillRoom = box(r, first).union(box(r, last))
                            textFrame = box(r, from).union(box(r, to))
                            spans.append((r, from, to))
                        }
                    }
                }
                if horizontal == .fill {
                    // Fill repeats the text across the box.
                    let one = runs.reduce(0) { $0 + measure.width($1.text, $1.font) }
                    let times = one > 0 ? max(1, min(Int(room2 / one), 1000)) : 1
                    runs = Array(repeating: runs, count: times).flatMap { $0 }
                    horizontal = .left
                }
                laid.append(Cell(reference: reference, frame: frame, textFrame: textFrame, runs: runs, horizontal: horizontal,
                                 vertical: vertical, wraps: wraps, indent: indent, rotation: rotation, stacked: stacked,
                                 scale: scale, fill: fill, hasComment: hasComment, fillAt: fillAt, room: spillRoom))
            }
        }
        cells = laid

        // Borders: each place's edges, but not inside a merged block.
        var borders: [Line] = []
        for r in block.rows where rows[r - top.row].size > 0 {
            for c in block.columns where columns[c - top.column].size > 0 {
                guard let border = styles.border(forStyle: style(r, c)) else { continue }
                let b = box(r, c)
                let merge = mergeAt[key(r, c)].map { merges[$0] }
                func edge(_ e: XlsBorder.Edge?, _ inside: Bool, _ from: CGPoint, _ to: CGPoint) {
                    guard let e, e.style != "none", !inside else { return }
                    let color = e.color.flatMap { XlsColor.resolve($0, theme: theme) } ?? 0
                    borders.append(Line(from: from, to: to, style: e.style, color: color, width: Self.lineWidth(e.style)))
                }
                edge(border.left, merge.map { c > $0.first.column } ?? false, CGPoint(x: b.minX, y: b.minY), CGPoint(x: b.minX, y: b.maxY))
                edge(border.right, merge.map { c < $0.last.column } ?? false, CGPoint(x: b.maxX, y: b.minY), CGPoint(x: b.maxX, y: b.maxY))
                edge(border.top, merge.map { r > $0.first.row } ?? false, CGPoint(x: b.minX, y: b.minY), CGPoint(x: b.maxX, y: b.minY))
                edge(border.bottom, merge.map { r < $0.last.row } ?? false, CGPoint(x: b.minX, y: b.maxY), CGPoint(x: b.maxX, y: b.maxY))
            }
        }
        self.borders = borders

        // Gridlines: between places, but not across a fill, inside a merged block or under spilled text.
        var grid: [Line] = []
        if sheet.showsGridLines {
            var spilled = Set<Int>()                        // a place whose right edge has text over it
            for span in spans where span.from < span.to { for c in span.from..<span.to { spilled.insert(key(span.row, c)) } }
            func line(_ from: CGPoint, _ to: CGPoint) {
                // Joined to the last when it carries straight on.
                if let last = grid.last, last.to == from, (last.from.x == to.x || last.from.y == to.y) {
                    grid[grid.count - 1] = Line(from: last.from, to: to, style: "thin", color: Self.gridLineColor, width: pixel)
                } else {
                    grid.append(Line(from: from, to: to, style: "thin", color: Self.gridLineColor, width: pixel))
                }
            }
            // Vertical: the right edge of each column, row by row.
            for c in block.columns where columns[c - top.column].size > 0 {
                for r in block.rows where rows[r - top.row].size > 0 {
                    let here = key(r, c)
                    let next = c < block.last.column ? key(r, c + 1) : nil
                    let sameMerge = next.map { mergeAt[here] != nil && mergeAt[here] == mergeAt[$0] } ?? false
                    if fills[here] != nil || next.map({ fills[$0] != nil }) == true || sameMerge || spilled.contains(here) { continue }
                    let b = box(r, c)
                    line(CGPoint(x: b.maxX, y: b.minY), CGPoint(x: b.maxX, y: b.maxY))
                }
            }
            // Horizontal: the bottom edge of each row, column by column.
            for r in block.rows where rows[r - top.row].size > 0 {
                for c in block.columns where columns[c - top.column].size > 0 {
                    let here = key(r, c)
                    let next = r < block.last.row ? key(r + 1, c) : nil
                    let sameMerge = next.map { mergeAt[here] != nil && mergeAt[here] == mergeAt[$0] } ?? false
                    if fills[here] != nil || next.map({ fills[$0] != nil }) == true || sameMerge { continue }
                    let b = box(r, c)
                    line(CGPoint(x: b.minX, y: b.maxY), CGPoint(x: b.maxX, y: b.maxY))
                }
            }
        }
        gridLines = grid
    }

    // MARK: Finding places

    /// The box of a place in the block (a merged block's whole box), nil outside it.
    public func frame(of reference: XlsCellReference) -> CGRect? {
        guard range.contains(reference) else { return nil }
        if let cell = cells.first(where: { $0.reference == reference }) { return cell.frame }
        let column = columns[reference.column - range.first.column], row = rows[reference.row - range.first.row]
        return CGRect(x: column.start, y: row.start, width: column.size, height: row.size)
    }

    /// The place at a point, nil in the headings or outside the block.
    public func reference(at point: CGPoint) -> XlsCellReference? {
        guard let column = Self.track(columns, at: point.x), let row = Self.track(rows, at: point.y) else { return nil }
        return XlsCellReference(row: row, column: column)
    }

    static func track(_ tracks: [Track], at position: CGFloat) -> Int? {
        var low = 0, high = tracks.count - 1
        while low <= high {
            let mid = (low + high) / 2
            let t = tracks[mid]
            if position < t.start { high = mid - 1 } else if position >= t.start + t.size { low = mid + 1 } else { return t.index }
        }
        return nil
    }

    // MARK: Working it out

    /// The block a sheet shows: its values, merges, and cells with a fill or border.
    static func extent(of sheet: XlsSheet) -> XlsRange {
        var lastRow = 0, lastColumn = 0
        let styles = sheet.book.styles
        var marked: [Int: Bool] = [:]
        func visible(_ style: Int) -> Bool {
            if let known = marked[style] { return known }
            let fill = styles.fill(forStyle: style).map { ($0.pattern ?? "none") != "none" } ?? false
            let border = styles.border(forStyle: style).map { b in
                [b.left, b.right, b.top, b.bottom].contains { $0 != nil && $0?.style != "none" }
            } ?? false
            marked[style] = fill || border
            return fill || border
        }
        for row in sheet.rows {
            for cell in row.cells where cell.value != .empty || cell.formula != nil || visible(cell.style) {
                lastRow = max(lastRow, row.index)
                lastColumn = max(lastColumn, cell.reference.column)
            }
        }
        for merge in sheet.mergedCells {
            lastRow = max(lastRow, merge.last.row)
            lastColumn = max(lastColumn, merge.last.column)
        }
        return XlsRange(first: XlsCellReference(row: 0, column: 0), last: XlsCellReference(row: lastRow, column: lastColumn))
    }

    /// A column's width in pixels from its width in the file (in characters of the widest digit, with padding),
    /// as Excel works it out.
    static func pixels(width: Double, digit: CGFloat) -> CGFloat {
        ((256 * CGFloat(width) + (128 / digit).rounded(.down)) / 256 * digit).rounded(.down)
    }

    static func lineWidth(_ style: String) -> CGFloat {
        switch style {
        case "medium", "mediumDashed", "mediumDashDot", "mediumDashDotDot", "slantDashDot": 1.5
        case "thick", "double": 2.25
        default: 0.75
        }
    }

    static func font(_ font: XlsFont?, theme: [UInt32], default base: Font) -> Font {
        guard let font else { return base }
        var out = base
        if let name = font.name { out.name = name }
        if let size = font.size, size > 0, size < 1000 { out.size = size }
        out.bold = font.bold
        out.italic = font.italic
        out.underline = switch font.underline {
        case nil, "none": .none
        case "double", "doubleAccounting": .double
        default: .single
        }
        out.strike = font.strike
        out.script = switch font.verticalAlign {
        case "superscript": .superscript
        case "subscript": .subscript
        default: .baseline
        }
        if let color = font.color, !color.automatic, let rgb = XlsColor.resolve(color, theme: theme) {
            out.color = rgb
        } else if font.color != nil {
            out.color = 0
        }
        return out
    }

    /// A fill as one colour: solid as it is, patterns as their two colours mixed in the pattern's measure.
    static func fill(_ fill: XlsFill?, theme: [UInt32]) -> UInt32? {
        guard let fill, let pattern = fill.pattern, pattern != "none" else { return nil }
        let front = fill.foreground.flatMap { XlsColor.resolve($0, theme: theme) } ?? 0x000000
        if pattern == "solid" { return front }
        let back = fill.background.flatMap { XlsColor.resolve($0, theme: theme) } ?? 0xFFFFFF
        let share: Double = switch pattern {
        case "gray0625": 0.0625
        case "gray125": 0.125
        case "lightGray": 0.25
        case "mediumGray": 0.5
        case "darkGray": 0.75
        default: 0.5
        }
        func mix(_ shift: UInt32) -> UInt32 {
            let a = Double((front >> shift) & 0xFF), b = Double((back >> shift) & 0xFF)
            return UInt32((a * share + b * (1 - share)).rounded()) << shift
        }
        return mix(16) | mix(8) | mix(0)
    }
}

// MARK: - Text with CoreText

/// CoreText fonts made once each, and text measured with them.
struct Measure {
    private var fonts: [XlsLayout.Font: CTFont] = [:]

    mutating func ctFont(_ font: XlsLayout.Font, scale: CGFloat = 1) -> CTFont {
        if scale == 1, let made = fonts[font] { return made }
        var size = CGFloat(font.size) * scale
        if font.script != .baseline { size *= 0.66 }
        let base = CTFontCreateWithName(font.name as CFString, size, nil)
        var traits = CTFontSymbolicTraits()
        if font.bold { traits.insert(.traitBold) }
        if font.italic { traits.insert(.traitItalic) }
        let made = traits.isEmpty ? base : (CTFontCreateCopyWithSymbolicTraits(base, size, nil, traits, traits) ?? base)
        if scale == 1 { fonts[font] = made }
        return made
    }

    mutating func attributed(_ runs: [XlsLayout.Run], scale: CGFloat = 1, alignment: CTTextAlignment = .left,
                             wraps: Bool = false) -> NSAttributedString {
        let out = NSMutableAttributedString()
        var align = alignment
        var breaking: CTLineBreakMode = wraps ? .byWordWrapping : .byClipping
        let paragraph = withUnsafeBytes(of: &align) { a in
            withUnsafeBytes(of: &breaking) { b in
                let settings = [CTParagraphStyleSetting(spec: .alignment, valueSize: a.count, value: a.baseAddress!),
                                CTParagraphStyleSetting(spec: .lineBreakMode, valueSize: b.count, value: b.baseAddress!)]
                return CTParagraphStyleCreate(settings, settings.count)
            }
        }
        for run in runs {
            var attributes: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): ctFont(run.font, scale: scale),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): cgColor(run.font.color),
                NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paragraph,
            ]
            switch run.font.underline {
            case .none: break
            case .single: attributes[NSAttributedString.Key(kCTUnderlineStyleAttributeName as String)] = CTUnderlineStyle.single.rawValue
            case .double: attributes[NSAttributedString.Key(kCTUnderlineStyleAttributeName as String)] = CTUnderlineStyle.double.rawValue
            }
            if run.font.script != .baseline {
                attributes[NSAttributedString.Key(kCTSuperscriptAttributeName as String)] = run.font.script == .superscript ? 1 : -1
            }
            out.append(NSAttributedString(string: run.text, attributes: attributes))
        }
        return out
    }

    mutating func width(_ text: String, _ font: XlsLayout.Font) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        let line = CTLineCreateWithAttributedString(attributed([XlsLayout.Run(text: text, font: font)]))
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }
}

func cgColor(_ rgb: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255, alpha: alpha)
}

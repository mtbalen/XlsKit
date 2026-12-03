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
        /// The accounting ones run the width of the cell in Excel, and make a row a little taller.
        public enum Underline: String, Sendable { case none, single, double, singleAccounting, doubleAccounting }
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

        /// The size it's drawn at: a superscript or subscript two-thirds of it, to a whole point, as Excel draws them.
        var drawnSize: Double { script == .baseline ? size : (size * 2 / 3).rounded() }
        /// How far it's drawn above the line's baseline (below, if less than nothing).
        var rise: CGFloat {
            switch script {
            case .baseline: 0
            case .superscript: (CGFloat(size) * 0.45).rounded()
            case .subscript: -(CGFloat(size) * 0.18).rounded()
            }
        }
        /// As drawn.
        var drawn: Font { var font = self; font.size = drawnSize; return font }
    }

    /// Text in one font.
    public struct Run: Hashable, Sendable {
        public var text: String
        public var font: Font
    }

    /// Where text goes across its box: Excel's General already settled (numbers right, text left, TRUE and errors
    /// centred).
    public enum Horizontal: String, Sendable { case left, center, right, justify, fill }
    /// Where text sits up and down a cell. `justify` and `distributed` spread its lines from top to bottom, and
    /// lines that overflow start at the top; one line is at the top when justified and in the middle when distributed.
    public enum Vertical: String, Sendable { case top, center, bottom, justify, distributed }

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
        /// How far above its bottom a bottom-aligned cell's last baseline is: Excel for the Mac sets every cell in a
        /// row on the baseline of the row's deepest font, its descent rounded and a point more.
        var lift: CGFloat = 0
        /// Whether the text is a number's "####": Excel centres it on the cell without its insets.
        var hashes = false
        /// Whether it shows a number: one too wide for its room, though not "#"s, is centred.
        var number = false
        /// Spaces in the text that a format's `_x` put there, by character, and the character each is as wide as.
        var paddings: [Int: Character] = [:]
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

    /// Which Excel to lay out as: they measure alike but not the same.
    public enum Excel: String, Sendable {
        /// Excel for the Mac: a pixel to a point, a column's digit the Normal font's rounded to a point, and every
        /// row without a height set by hand fitted to its text when the file is opened. Checked against Excel itself.
        case mac
        /// Excel for Windows: 96 pixels to an inch, and rows as high as the file says.
        case windows
    }
    public let excel: Excel

    public static let gridLineColor: UInt32 = 0xD9D9D9
    /// Excel for the Mac's gridlines, a little darker.
    public static let macGridLineColor: UInt32 = 0xD4D4D4
    public static let headingFill: UInt32 = 0xF2F2F2
    public static let headingText: UInt32 = 0x595959
    public static let headingLine: UInt32 = 0xC8C8C8

    /// Lays out `range` of the sheet, or the block holding its values, merges, fills and borders. `headings` leaves
    /// room for row numbers and column letters, drawn as Excel draws them. Throws `XlsError.tooLarge` for a block of
    /// more than `limit` places.
    public init(_ sheet: XlsSheet, range: XlsRange? = nil, options: XlsDisplayOptions = .init(), headings: Bool = false,
                excel: Excel = .mac, limit: Int = XlsSheet.defaultPlaceLimit) throws {
        self.excel = excel
        let styles = sheet.book.styles
        let theme = sheet.book.themeColors
        let block = range ?? Self.extent(of: sheet)
        let (rowCount, overflowR) = block.rows.count.multipliedReportingOverflow(by: 1)
        let (places, overflow) = rowCount.multipliedReportingOverflow(by: block.columns.count)
        guard !overflow, !overflowR, places <= limit else { throw XlsError.tooLarge(places: overflow ? .max : places, limit: limit) }
        self.range = block

        // Excel's Normal font sets the measure: a column's width counts its widest digit, rounded to a whole pixel.
        let normal = Self.font(styles.fonts.first, theme: theme, default: Font(name: "Calibri", size: 11))
        font = normal
        var measure = Measure()
        measure.rounded = excel == .mac
        let pixel: CGFloat = excel == .mac ? 1 : 0.75
        let digit = max(1, (measure.width("0", normal) / pixel).rounded())
        let normalLine = Self.lineHeight(normal, measure: &measure)
        // A row the file doesn't have: the sheet's default, or Excel's own (the Mac's, of its 12-point font).
        let rowHeight = sheet.defaultRowHeight.map { CGFloat($0) } ?? (excel == .mac ? 16 : (CGFloat(normal.size) * 15 / 11).rounded(.up))

        // Columns.
        let headingSize = headings
            ? CGSize(width: (CGFloat(String(block.last.row + 1).count) * digit + 10) * pixel, height: excel == .mac ? 16 : rowHeight)
            : .zero
        self.headings = headingSize
        var columnFormat: [Int: XlsColumnFormat] = [:]
        for format in sheet.columns {
            let from = max(format.columns.lowerBound, block.first.column), to = min(format.columns.upperBound, block.last.column)
            if from <= to { for c in from...to { columnFormat[c] = format } }
        }
        let defaultPixels: CGFloat
        if let width = sheet.defaultColumnWidth {
            defaultPixels = Self.pixels(width: width, digit: digit)
        } else if let base = sheet.baseColumnWidth {
            defaultPixels = excel == .mac ? CGFloat(base) * digit + 5 : ((CGFloat(base) * digit + 5) / 8).rounded(.up) * 8
        } else {
            defaultPixels = excel == .mac ? Self.macDefaultWidth(digit: digit) : ((8 * digit + 5) / 8).rounded(.up) * 8
        }
        var x = headingSize.width
        var columns: [Track] = []
        // Each column's width in characters, where the file sets it: General counts its digits from it.
        var widthInCharacters: [CGFloat?] = []
        for c in block.columns {
            let format = columnFormat[c]
            widthInCharacters.append(format?.width.map { CGFloat($0) } ?? sheet.defaultColumnWidth.map { CGFloat($0) })
            let width: CGFloat = format?.hidden == true ? 0
                : (format?.width.map { Self.pixels(width: $0, digit: digit) } ?? defaultPixels) * pixel
            columns.append(Track(index: c, start: x, size: width))
            x += width
        }

        // Rows: on the Mac, each row without a height set by hand is as high as its tallest text.
        var rowsByIndex: [Int: XlsRow] = [:]
        for row in sheet.rows where block.rows.contains(row.index) { rowsByIndex[row.index] = row }
        let mergedAcross = sheet.mergedCells.filter { $0.first.row != $0.last.row || $0.first.column != $0.last.column }
        var fitFormats: [Int: Parsed] = [:]
        func fitted(_ row: XlsRow) -> CGFloat {
            var height = normalLine
            for cell in row.cells where cell.value != .empty && cell.value != .text("") {
                // Excel doesn't fit rows to merged cells.
                if !mergedAcross.isEmpty, mergedAcross.contains(where: { $0.contains(cell.reference) }) { continue }
                let s = cell.style
                let format = styles.cellFormats.indices.contains(s) ? styles.cellFormats[s] : nil
                let alignment = format?.alignment ?? XlsAlignment()
                if alignment.rotation != 0 { continue }
                let cellFont = Self.font(styles.font(forStyle: s), theme: theme, default: normal)
                var fonts = [cellFont]
                if let rich = cell.richText { fonts = rich.runs.map { Self.font($0.font, theme: theme, default: cellFont) } }
                var line = fonts.map { Self.lineHeight($0, measure: &measure) }.max() ?? normalLine
                // A superscript and a subscript on one line take a point more than either.
                if fonts.contains(where: { $0.script == .superscript }), fonts.contains(where: { $0.script == .subscript }) { line += 1 }
                var lines = 1
                if alignment.wrapText, block.columns.contains(cell.reference.column) {
                    let text = Parsed.unmarked(sheet.shown(of: cell, options: options, formats: &fitFormats).text)
                    // Excel for the Mac fits a row to its text wrapped narrower than it draws it: eight points in.
                    let room = columns[cell.reference.column - block.first.column].size - (excel == .mac ? 8 : 2 * Self.textInset)
                        - CGFloat(alignment.indent) * digit * pixel
                    let runs = cell.richText.map { $0.runs.map { Run(text: $0.text, font: Self.font($0.font, theme: theme, default: cellFont)) } }
                        ?? [Run(text: text, font: cellFont)]
                    lines = measure.lines(runs, width: max(1, room))
                }
                height = max(height, lines > 1 ? CGFloat(lines) * (line + 1) : line)
            }
            return min(height, 409)
        }
        var y = headingSize.height
        var rows: [Track] = []
        for r in block.rows {
            let height: CGFloat
            if let row = rowsByIndex[r] {
                if row.hidden {
                    height = 0
                } else if let set = row.height, row.customHeight || excel == .windows {
                    height = CGFloat(set)
                } else if sheet.defaultRowHeightIsCustom || excel == .windows {
                    height = rowHeight
                } else {
                    height = fitted(row)
                }
            } else if excel == .mac, !sheet.defaultRowHeightIsCustom, mergedAcross.contains(where: { $0.rows.contains(r) }) {
                // A merged block makes its rows, fitted as empty ones are.
                height = normalLine
            } else {
                height = rowHeight
            }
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

                // What text must leave of its column to fit: Excel for the Mac's measured margin (less for fonts
                // whose digit is under 5 points), or the two insets.
                let pad = excel == .mac ? (digit < 5 ? 3 : 5) * pixel : 2 * inset
                // The text. General shows as many characters as the column holds, and never fewer than one.
                let isGeneralFormat = sheet.numberFormat(of: here, options: options).lowercased() == "general"
                var cellOptions = options
                var shown = sheet.shown(of: here, options: cellOptions, formats: &formats)
                // A General number too wide as measured for the characters it's given is "####", as any number is.
                var tooWide = false
                if isGeneralFormat, case .number = here.value {
                    // One character fewer than the column's width in characters where the file sets it, and at most
                    // ten where it doesn't; never fewer than one.
                    // A minus sign is one of a column's characters (not of the eleven General keeps to anyway).
                    let wide = merge == nil ? widthInCharacters[c - top.column] ?? 11 : 11
                    let negative = if case .number(let n) = here.value, n < 0 { true } else { false }
                    let columnRoom = max(1, Int(wide.rounded(.down)) - 1)
                    cellOptions.generalCharacters = min(options.generalCharacters, negative ? max(1, columnRoom - 1) : columnRoom)
                    shown = sheet.shown(of: here, options: cellOptions, formats: &formats)
                    // Unless that leaves it nothing to show but "#"s: then the sign has the room the number would.
                    if negative, shown.text.dropFirst().allSatisfy({ $0 == "#" }), cellOptions.generalCharacters < min(options.generalCharacters, columnRoom) {
                        cellOptions.generalCharacters = min(options.generalCharacters, columnRoom)
                        shown = sheet.shown(of: here, options: cellOptions, formats: &formats)
                    }
                    // So is one General gives as "#"s itself: Excel fills the cell with them, without the sign.
                    let digits = shown.text.hasPrefix("-") ? shown.text.dropFirst() : Substring(shown.text)
                    tooWide = (cellOptions.generalCharacters > 1
                        && measure.width(Parsed.unmarked(shown.text), cellFont) > frame.width - pad)
                        || (!digits.isEmpty && digits.allSatisfy { $0 == "#" })
                }
                var textFont = cellFont
                if let color = shown.color { textFont.color = color }

                let isNumber: Bool
                if case .number = here.value { isNumber = true } else { isNumber = false }
                // General shows as many characters as the column holds, even a digit wider than a narrow column:
                // only what it can't fit at all is "#".
                let isGeneral = isGeneralFormat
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
                case "center": .center
                case "justify": .justify
                case "distributed": .distributed
                default: .bottom
                }
                let rotation = alignment.rotation == 255 ? 0
                    : alignment.rotation > 90 ? -(alignment.rotation - 90) : alignment.rotation
                let stacked = alignment.rotation == 255
                // Stacked letters are centred unless the cell says otherwise.
                if stacked, alignment.horizontal == nil || alignment.horizontal == "general" { horizontal = .center }
                // Turned text in General alignment sits on the side its foot is on: right when it falls to the right,
                // and when it reads straight upwards.
                if rotation < 0 && rotation != -90 || rotation == 90, horizontal == .left, alignment.horizontal == nil || alignment.horizontal == "general" {
                    horizontal = .right
                }
                let wraps = alignment.wrapText || horizontal == .justify || stacked
                let indent = CGFloat(alignment.indent) * digit * pixel
                let room2 = frame.width - 2 * inset - indent

                var runs: [Run]
                var fillAt: (offset: Int, count: Int)?
                var paddings: [Int: Character] = [:]
                var rest: CGFloat? = nil                    // with a fill, the width of the rest
                var spillRoom: CGRect?
                if let rich = here.richText, shown.fill == nil, Parsed.unmarked(shown.text) == rich.text {
                    runs = rich.runs.map { Run(text: $0.text, font: Self.font($0.font, theme: theme, default: cellFont)) }
                } else {
                    var (text, padded, fillOffset) = Parsed.laidOut(shown.text)
                    paddings = padded
                    // A fill takes the room the rest leaves, the rest measured with its paddings as wide as they pad.
                    if let character = shown.fill, let at = fillOffset {
                        var measured = Array(text)
                        for (i, wide) in paddings { measured[i] = wide }
                        // Excel for the Mac fills what its insets leave.
                        let room = excel == .mac
                            ? frame.width - XlsLayout.leftInset(textFont, measure: &measure) - XlsLayout.rightInset - indent : room2
                        rest = measure.width(String(measured), textFont)
                        let spare = room - rest!
                        let one = measure.width(String(character), textFont)
                        let count = one > 0 && spare > 0 ? min(Int(spare / one), 1000) : 0
                        fillAt = (at, count)
                        let index = text.index(text.startIndex, offsetBy: at)
                        text.insert(contentsOf: String(repeating: character, count: count), at: index)
                        paddings = Dictionary(uniqueKeysWithValues: paddings.map { ($0.key >= at ? $0.key + count : $0.key, $0.value) })
                        horizontal = .left
                    }
                    runs = [Run(text: text, font: textFont)]
                }
                if stacked {
                    runs = runs.map { Run(text: $0.text.map(String.init).joined(separator: "\n"), font: $0.font) }
                    paddings = [:]
                }

                var scale: CGFloat = 1
                var textFrame = frame
                var hashes = false
                if !wraps, rotation == 0 {
                    var wide = runs.reduce(0) { $0 + measure.width($1.text, $1.font) }
                    if !paddings.isEmpty, runs.count == 1 {
                        var measured = Array(runs[0].text)
                        for (i, character) in paddings where i < measured.count { measured[i] = character }
                        wide = measure.width(String(measured), runs[0].font)
                    }
                    if alignment.shrinkToFit, wide > room2, wide > 0 {
                        scale = max(0.1, room2 / wide)
                        if excel == .mac, let size = runs.map(\.font.size).max(), size > 0 {
                            // Excel for the Mac shrinks to a whole point size, the largest that fits.
                            let room = frame.width - pad - indent
                            var points = max(1, (size * Double(scale)).rounded(.down))
                            func width(at points: Double) -> CGFloat {
                                runs.reduce(0) { total, run in
                                    var font = run.font
                                    font.size = run.font.size * points / size
                                    return total + measure.width(run.text, font)
                                }
                            }
                            while points < size, width(at: points + 1) <= room { points += 1 }
                            while points > 1, width(at: points) > room { points -= 1 }
                            scale = CGFloat(points / size)
                        }
                    } else if isNumber, isGeneral ? tooWide : (rest ?? wide) > frame.width - pad - indent {
                        // Numbers don't spill: as many "#" as fit, centred; General's keep one, others none. Where
                        // the format pads (`_x`), its place is left blank, a "#" wide, as Excel for the Mac draws it
                        // (its text has a "#" there all the same).
                        let one = measure.width("#", textFont)
                        let count = one > 0 ? max(isGeneral ? 1 : 0, Int((frame.width - pad) / one)) : 1
                        var blanks: [Int: Character] = [:]
                        if !isGeneral, runs.count == 1 {
                            // The text's characters in order, the fill not among them.
                            var at = 0
                            for (i, _) in runs[0].text.enumerated() where at < count {
                                if let fill = fillAt, i >= fill.offset, i < fill.offset + fill.count { continue }
                                if paddings[i] != nil { blanks[at] = "#" }
                                at += 1
                            }
                        }
                        runs = [Run(text: String(repeating: "#", count: count), font: textFont)]
                        horizontal = .center
                        hashes = true
                        fillAt = nil
                        paddings = blanks
                    } else if !isNumber, merge == nil, horizontal != .fill,
                              wide > (excel == .mac ? frame.width - XlsLayout.leftInset(textFont, measure: &measure) - 1 - indent : room2) {
                        // Text spills over empty neighbours: rightwards from the left, leftwards from the right. On the
                        // Mac, only text that would reach the gridline on its cell's right: what doesn't stays in its
                        // cell, its border drawn.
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
                    paddings = [:]
                }
                laid.append(Cell(reference: reference, frame: frame, textFrame: textFrame, runs: runs, horizontal: horizontal,
                                 vertical: vertical, wraps: wraps, indent: indent, rotation: rotation, stacked: stacked,
                                 scale: scale, fill: fill, hasComment: hasComment, fillAt: fillAt, room: spillRoom))
                laid[laid.count - 1].hashes = hashes
                laid[laid.count - 1].number = isNumber
                laid[laid.count - 1].paddings = paddings
            }
        }
        // Each row's baseline: its deepest font's descent, rounded, and a point; never above the Normal font's.
        let normalLift = CTFontGetDescent(measure.ctFont(normal)).rounded() + 1
        var deepest: [Int: CGFloat] = [:]
        for cell in laid where cell.rotation == 0 && !cell.stacked {
            for run in cell.runs where !run.text.isEmpty {
                // A subscript's descent, below its drop; an accounting underline's three points.
                let accounting: CGFloat = run.font.underline == .singleAccounting || run.font.underline == .doubleAccounting ? 3 : 0
                let descent = CTFontGetDescent(measure.ctFont(run.font.drawn)).rounded() + 1 - run.font.rise + accounting
                deepest[cell.reference.row] = max(deepest[cell.reference.row] ?? 0, descent)
            }
        }
        for i in laid.indices { laid[i].lift = max(normalLift, deepest[laid[i].reference.row] ?? 0) }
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
                    borders.append(Line(from: from, to: to, style: e.style, color: color, width: Self.lineWidth(e.style) / 0.75 * pixel))
                }
                edge(border.left, merge.map { c > $0.first.column } ?? false, CGPoint(x: b.minX, y: b.minY), CGPoint(x: b.minX, y: b.maxY))
                edge(border.right, merge.map { c < $0.last.column } ?? false, CGPoint(x: b.maxX, y: b.minY), CGPoint(x: b.maxX, y: b.maxY))
                edge(border.top, merge.map { r > $0.first.row } ?? false, CGPoint(x: b.minX, y: b.minY), CGPoint(x: b.maxX, y: b.minY))
                edge(border.bottom, merge.map { r < $0.last.row } ?? false, CGPoint(x: b.minX, y: b.maxY), CGPoint(x: b.maxX, y: b.maxY))
                // Diagonals cross the cell, or the merged block from its first cell.
                if border.diagonalUp || border.diagonalDown, merge.map({ $0.first == XlsCellReference(row: r, column: c) }) ?? true {
                    let whole = merge.map(box) ?? b
                    if border.diagonalUp {
                        edge(border.diagonal, false, CGPoint(x: whole.minX, y: whole.maxY), CGPoint(x: whole.maxX, y: whole.minY))
                    }
                    if border.diagonalDown {
                        edge(border.diagonal, false, CGPoint(x: whole.minX, y: whole.minY), CGPoint(x: whole.maxX, y: whole.maxY))
                    }
                }
            }
        }
        // Text spilling over a cell's edge hides the border there, as it does the gridline.
        if !spans.isEmpty {
            var hidden: [(x: CGFloat, top: CGFloat, bottom: CGFloat)] = []
            for span in spans where span.from < span.to {
                for c in span.from..<span.to {
                    let b = box(span.row, c)
                    hidden.append((b.maxX, b.minY, b.maxY))
                }
            }
            borders.removeAll { line in
                line.from.x == line.to.x && hidden.contains { $0.x == line.from.x && min(line.from.y, line.to.y) >= $0.top
                    && max(line.from.y, line.to.y) <= $0.bottom }
            }
        }
        self.borders = borders

        // Gridlines: between places, but not across a fill, inside a merged block or under spilled text.
        var grid: [Line] = []
        let gridColor = excel == .mac ? Self.macGridLineColor : Self.gridLineColor
        if sheet.showsGridLines {
            var spilled = Set<Int>()                        // a place whose right edge has text over it
            for span in spans where span.from < span.to { for c in span.from..<span.to { spilled.insert(key(span.row, c)) } }
            func line(_ from: CGPoint, _ to: CGPoint) {
                // Joined to the last when it carries straight on.
                if let last = grid.last, last.to == from, (last.from.x == to.x || last.from.y == to.y) {
                    grid[grid.count - 1] = Line(from: last.from, to: to, style: "thin", color: gridColor, width: pixel)
                } else {
                    grid.append(Line(from: from, to: to, style: "thin", color: gridColor, width: pixel))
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

    /// The block a sheet shows: its values, merges, and cells with a fill or border. It's what a layout covers when
    /// given no range; a viewer of large sheets can lay out part of it.
    public static func extent(of sheet: XlsSheet) -> XlsRange {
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

    /// A column's width in Excel for the Mac when the sheet gives none, by the Normal font's digit: as Excel gives it.
    static func macDefaultWidth(digit: CGFloat) -> CGFloat {
        let known: [Int: CGFloat] = [4: 43, 5: 55, 6: 65, 7: 75, 8: 85, 10: 107]
        return known[Int(digit)] ?? (10.7 * digit).rounded()
    }

    /// How high Excel for the Mac makes a row for a line of text in a font: `round(k × size + 1)` points, `k` the
    /// face's own, as Excel gave it; a face not measured is estimated from its metrics. A superscript or subscript
    /// takes two points more, an accounting underline three.
    static func lineHeight(_ font: Font, measure: inout Measure) -> CGFloat {
        let k = lineFactors[font.name.lowercased()] ?? measure.lineFactor(font)
        var height = (CGFloat(k * font.size) + 1.5).rounded(.down)
        if font.script != .baseline { height += 2 }
        if font.underline == .singleAccounting || font.underline == .doubleAccounting { height += 3 }
        return height
    }

    /// Each face's line height in points to a point of size, as Excel for the Mac lays rows out: measured by
    /// `scripts/layout-oracle` (Calibri, Aptos Narrow, Arial and Times New Roman at every size from 6 to 72 points; the
    /// rest at 409). A face the Mac lacks is measured in the one Excel puts in its place.
    static let lineFactors: [String: Double] = [
        "calibri": 1.269, "calibri light": 1.269, "aptos": 1.2812, "aptos narrow": 1.282, "aptos display": 1.3178,
        "arial": 1.212, "arial narrow": 1.2127, "arial black": 1.511, "times new roman": 1.216, "times": 1.216,
        "cambria": 1.2225, "candara": 1.4914, "consolas": 1.423, "constantia": 1.4645, "corbel": 1.4621,
        "courier new": 1.3007, "courier": 1.3007, "garamond": 1.2641, "georgia": 1.22, "tahoma": 1.2054,
        "verdana": 1.22, "trebuchet ms": 1.2225, "century gothic": 1.2298, "helvetica": 1.2298,
        "helvetica neue": 1.2372, "gill sans mt": 1.2298, "book antiqua": 1.2812, "palatino linotype": 1.3961,
        "lucida console": 1.2103, "franklin gothic book": 1.2176, "comic sans ms": 1.4963, "impact": 1.2298,
        "segoe ui": 1.4083, "menlo": 1.2347, "avenir next": 1.3667, "futura": 1.3619, "optima": 1.2885,
        "baskerville": 1.2469, "american typewriter": 1.2494, "geneva": 1.3716, "lucida grande": 1.2103,
        "microsoft sans serif": 1.2103, "century schoolbook": 1.2152, "rockwell": 1.2274, "bookman old style": 1.2323,
        "ms gothic": 1.1418, "hiragino sans": 1.6186, "pingfang sc": 1.4621, "sitka text": 1.4474, "grandview": 1.3081,
        "seaford": 1.3936, "tenorite": 1.4817, "skeena": 1.3301, "bierstadt": 1.4474, "abadi": 1.2885,
    ]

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
        case "double": .double
        case "singleAccounting": .singleAccounting
        case "doubleAccounting": .doubleAccounting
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
    /// Each glyph's width rounded to a whole point, as Excel for the Mac measures.
    var rounded = false

    mutating func ctFont(_ font: XlsLayout.Font, scale: CGFloat = 1) -> CTFont {
        if scale == 1, let made = fonts[font] { return made }
        let size = CGFloat(font.size) * scale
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
                NSAttributedString.Key(kCTFontAttributeName as String): ctFont(run.font.drawn, scale: scale),
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): cgColor(run.font.color),
                NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paragraph,
            ]
            // Excel for the Mac neither kerns nor joins letters.
            if rounded {
                attributes[NSAttributedString.Key(kCTKernAttributeName as String)] = 0
                attributes[NSAttributedString.Key(kCTLigatureAttributeName as String)] = 0
            }
            switch run.font.underline {
            case .none: break
            case .single, .singleAccounting:
                attributes[NSAttributedString.Key(kCTUnderlineStyleAttributeName as String)] = CTUnderlineStyle.single.rawValue
            case .double, .doubleAccounting: attributes[NSAttributedString.Key(kCTUnderlineStyleAttributeName as String)] = CTUnderlineStyle.double.rawValue
            }
            out.append(NSAttributedString(string: run.text, attributes: attributes))
        }
        return out
    }

    /// How many lines text takes wrapped to a width.
    mutating func lines(_ runs: [XlsLayout.Run], width: CGFloat) -> Int {
        let rounded = self.rounded
        return SetText(runs, rounded: rounded, measure: &self).lines(width: width).count
    }

    /// A face's line factor estimated from its metrics, for one Excel wasn't asked about: its ascent, descent and
    /// leading, a twentieth more, as the measured faces come out on average.
    mutating func lineFactor(_ font: XlsLayout.Font) -> Double {
        let ct = ctFont(XlsLayout.Font(name: font.name, size: 100))
        return Double(CTFontGetAscent(ct) + CTFontGetDescent(ct) + CTFontGetLeading(ct)) / 100 * 1.05
    }

    mutating func width(_ text: String, _ font: XlsLayout.Font) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        let key = Measured(text: text, font: font, rounded: rounded)
        if let known = widths[key] { return known }
        let rounded = self.rounded
        let width = SetText([XlsLayout.Run(text: text, font: font)], rounded: rounded, measure: &self).width
        // Sheets repeat their text: each width is set once (a sheet of distinct text keeps a bounded few).
        if widths.count > 50_000 { widths.removeAll(keepingCapacity: true) }
        widths[key] = width
        return width
    }

    private struct Measured: Hashable { let text: String; let font: XlsLayout.Font; let rounded: Bool }
    private var widths: [Measured: CGFloat] = [:]
}

func cgColor(_ rgb: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255, alpha: alpha)
}

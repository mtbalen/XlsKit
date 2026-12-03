import Foundation

/// A cell's place: its row and column counted from 0 (so A1 is row 0, column 0), as `"B7"` writes it.
public struct XlsCellReference: Hashable, Comparable, Sendable, CustomStringConvertible {
    /// Excel's own limits: 1,048,576 rows and 16,384 columns (A to XFD).
    public static let maxRows = 1 << 20
    public static let maxColumns = 1 << 14

    public let row: Int
    public let column: Int

    public init(row: Int, column: Int) {
        self.row = row
        self.column = column
    }

    /// From an A1 reference (`"B7"`, `"$B$7"`, any case); nil when it isn't one, or lies outside Excel's sheet.
    public init?(_ text: some StringProtocol) {
        var column = 0, row = 0, letters = 0, digits = 0
        var bytes = Substring(text).utf8.makeIterator()
        var byte = bytes.next()
        if byte == UInt8(ascii: "$") { byte = bytes.next() }
        while let b = byte, let value = Self.letter(b) {
            column = column * 26 + value
            letters += 1
            guard letters <= 3 else { return nil }
            byte = bytes.next()
        }
        if byte == UInt8(ascii: "$") { byte = bytes.next() }
        while let b = byte, b >= 0x30, b <= 0x39 {
            row = row * 10 + Int(b - 0x30)
            digits += 1
            guard digits <= 7 else { return nil }
            byte = bytes.next()
        }
        guard byte == nil, letters > 0, digits > 0, row >= 1, row <= Self.maxRows, column >= 1, column <= Self.maxColumns
        else { return nil }
        self.row = row - 1
        self.column = column - 1
    }

    static func letter(_ byte: UInt8) -> Int? {
        switch byte {
        case 0x41...0x5A: Int(byte - 0x40)
        case 0x61...0x7A: Int(byte - 0x60)
        default: nil
        }
    }

    /// The column's letters: 0 is "A", 25 "Z", 26 "AA".
    public static func columnName(_ column: Int) -> String {
        var n = column + 1
        var out: [Character] = []
        while n > 0 {
            let rest = (n - 1) % 26
            out.append(Character(Unicode.Scalar(UInt8(65 + rest))))
            n = (n - 1) / 26
        }
        return String(out.reversed())
    }

    /// The column numbered from its letters ("A" is 0), or nil.
    public static func column(named letters: some StringProtocol) -> Int? {
        var column = 0
        for byte in letters.utf8 {
            guard let value = letter(byte) else { return nil }
            column = column * 26 + value
            guard column <= maxColumns else { return nil }
        }
        return column > 0 ? column - 1 : nil
    }

    public var description: String { "\(Self.columnName(column))\(row + 1)" }

    public static func < (a: Self, b: Self) -> Bool {
        (a.row, a.column) < (b.row, b.column)
    }
}

/// A block of cells, from its top left to its bottom right inclusive, as `"A1:C4"` writes it.
public struct XlsRange: Hashable, Sendable, CustomStringConvertible {
    public let first: XlsCellReference
    public let last: XlsCellReference

    public init(first: XlsCellReference, last: XlsCellReference) {
        self.first = XlsCellReference(row: min(first.row, last.row), column: min(first.column, last.column))
        self.last = XlsCellReference(row: max(first.row, last.row), column: max(first.column, last.column))
    }

    /// From `"A1:C4"` or a single cell's `"B2"`; whole columns (`"A:C"`) and rows (`"2:5"`) run to the sheet's edge.
    public init?(_ text: some StringProtocol) {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        if parts.count == 1, let cell = XlsCellReference(parts[0]) {
            self.init(first: cell, last: cell)
            return
        }
        guard parts.count == 2 else { return nil }
        if let a = XlsCellReference(parts[0]), let b = XlsCellReference(parts[1]) {
            self.init(first: a, last: b)
        } else if let a = XlsCellReference.column(named: parts[0].drop { $0 == "$" }),
                  let b = XlsCellReference.column(named: parts[1].drop { $0 == "$" }) {
            self.init(first: XlsCellReference(row: 0, column: a),
                      last: XlsCellReference(row: XlsCellReference.maxRows - 1, column: b))
        } else if let a = Int(parts[0].drop { $0 == "$" }), let b = Int(parts[1].drop { $0 == "$" }),
                  (1...XlsCellReference.maxRows).contains(a), (1...XlsCellReference.maxRows).contains(b) {
            self.init(first: XlsCellReference(row: a - 1, column: 0),
                      last: XlsCellReference(row: b - 1, column: XlsCellReference.maxColumns - 1))
        } else {
            return nil
        }
    }

    public var rows: ClosedRange<Int> { first.row...last.row }
    public var columns: ClosedRange<Int> { first.column...last.column }

    public func contains(_ cell: XlsCellReference) -> Bool {
        rows.contains(cell.row) && columns.contains(cell.column)
    }

    public var description: String { first == last ? first.description : "\(first):\(last)" }
}

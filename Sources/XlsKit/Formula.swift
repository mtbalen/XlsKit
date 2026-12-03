import Foundation

/// Formulas moved as Excel moves them when one is filled across a block: a shared formula is written once, in its
/// block's first cell, and each other cell of the block has it with its relative references moved by the cell's
/// distance from the first. Absolute parts (`$A`, `$1`) stay; text in quotes, sheet names and structured references
/// (`Table1[Amount]`) aren't references to move.
enum FormulaShift {
    static func shift(_ formula: String, rows: Int, columns: Int) -> String {
        if rows == 0, columns == 0 { return formula }
        let chars = Array(formula)
        var out = ""
        out.reserveCapacity(chars.count + 8)
        var at = 0
        while at < chars.count {
            let c = chars[at]
            switch c {
            case "\"", "'":
                // A string, or a quoted sheet name; a doubled quote is the quote itself.
                out.append(c)
                at += 1
                while at < chars.count {
                    out.append(chars[at])
                    if chars[at] == c {
                        if at + 1 < chars.count, chars[at + 1] == c { out.append(c); at += 2; continue }
                        at += 1
                        break
                    }
                    at += 1
                }
            case "[":
                // A structured reference or an external workbook's number, nested brackets and all.
                var depth = 0
                while at < chars.count {
                    let d = chars[at]
                    out.append(d)
                    at += 1
                    if d == "'", at < chars.count { out.append(chars[at]); at += 1; continue }
                    if d == "[" { depth += 1 } else if d == "]" { depth -= 1; if depth == 0 { break } }
                }
            case _ where isNameChar(c):
                let start = at
                while at < chars.count, isNameChar(chars[at]) { at += 1 }
                let token = String(chars[start..<at])
                let next: Character? = at < chars.count ? chars[at] : nil
                let before: Character? = start > 0 ? chars[start - 1] : nil
                if next == "(" || next == "!" {
                    out += token                                 // a function, or a sheet's name
                } else if let moved = moveCell(token, rows: rows, columns: columns) {
                    out += moved
                } else if next == ":" || before == ":" {
                    out += moveColumnOrRow(token, rows: rows, columns: columns) ?? token
                } else {
                    out += token
                }
            default:
                out.append(c)
                at += 1
            }
        }
        return out
    }

    static func isNameChar(_ c: Character) -> Bool {
        c.isLetter || c.isNumber || c == "_" || c == "." || c == "$" || c == "\\"
    }

    /// A cell reference ("B$7") moved; nil when the token isn't one. Moved off the sheet, it's "#REF!".
    static func moveCell(_ token: String, rows: Int, columns: Int) -> String? {
        let chars = Array(token)
        var at = 0
        let columnFixed = at < chars.count && chars[at] == "$"
        if columnFixed { at += 1 }
        let lettersStart = at
        while at < chars.count, chars[at].isASCII, chars[at].isLetter { at += 1 }
        let letters = String(chars[lettersStart..<at])
        guard (1...3).contains(letters.count) else { return nil }
        let rowFixed = at < chars.count && chars[at] == "$"
        if rowFixed { at += 1 }
        let digitsStart = at
        while at < chars.count, chars[at].isASCII, chars[at].isNumber { at += 1 }
        guard at == chars.count, at > digitsStart, at - digitsStart <= 7,
              let column = XlsCellReference.column(named: letters), let row = Int(String(chars[digitsStart..<at])),
              row >= 1, row <= XlsCellReference.maxRows else { return nil }
        let newColumn = columnFixed ? column : column + columns
        let newRow = rowFixed ? row - 1 : row - 1 + rows
        guard (0..<XlsCellReference.maxColumns).contains(newColumn), (0..<XlsCellReference.maxRows).contains(newRow) else {
            return "#REF!"
        }
        return (columnFixed ? "$" : "") + XlsCellReference.columnName(newColumn) + (rowFixed ? "$" : "") + String(newRow + 1)
    }

    /// One end of a whole-column ("B:D") or whole-row ("3:5") range, moved.
    static func moveColumnOrRow(_ token: String, rows: Int, columns: Int) -> String? {
        let fixed = token.hasPrefix("$")
        let body = fixed ? String(token.dropFirst()) : token
        if body.allSatisfy({ $0.isASCII && $0.isLetter }), let column = XlsCellReference.column(named: body) {
            let moved = fixed ? column : column + columns
            guard (0..<XlsCellReference.maxColumns).contains(moved) else { return "#REF!" }
            return (fixed ? "$" : "") + XlsCellReference.columnName(moved)
        }
        if body.allSatisfy({ $0.isASCII && $0.isNumber }), body.count <= 7, let row = Int(body) {
            let moved = fixed ? row : row + rows
            guard (1...XlsCellReference.maxRows).contains(moved) else { return "#REF!" }
            return (fixed ? "$" : "") + String(moved)
        }
        return nil
    }
}

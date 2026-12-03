import CoreGraphics
import CoreText
import Foundation
import Testing
@testable import XlsKit

/// Excel's fonts, registered for this process from inside Excel, where it's installed.
enum ExcelFonts {
    static let registered: Bool = {
        let folder = URL(fileURLWithPath: "/Applications/Microsoft Excel.app/Contents/Resources/DFonts")
        guard let urls = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return false }
        for url in urls where ["ttf", "otf", "ttc"].contains(url.pathExtension.lowercased()) {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        return true
    }()

}

/// Layouts held to Excel's own (`Fixtures/ExcelLayout.json`, from `scripts/layout-oracle`): Excel for the Mac opened
/// workbooks of widths, heights, fonts, alignment, spilling, fills, borders, merges and formats, and gave each
/// column's and row's size and place in points, and each cell's text as it shows it. Excel's fonts (Calibri, Aptos)
/// come inside Office, so these run where Office is installed.
@Suite(.enabled(if: ExcelFonts.registered, "needs Excel's fonts, from Microsoft Excel.app"))
struct ExcelLayoutTests {
    struct Oracle: Decodable {
        struct Book: Decodable { let workbook: String; let sheets: [Sheet] }
        struct Sheet: Decodable {
            let name: String
            let range: String
            let picture: String?
            let columns: [[Double]]
            let rows: [[Double]]
            let cells: [String: String]
        }
        let workbooks: [Book]
    }

    static let oracle: Oracle = try! JSONDecoder().decode(Oracle.self, from: Data(contentsOf: Made.fixture("ExcelLayout.json")))

    static func layouts() throws -> [(String, Oracle.Sheet, XlsLayout)] {
        var out: [(String, Oracle.Sheet, XlsLayout)] = []
        for book in oracle.workbooks {
            let workbook = try XlsReader.read(Made.fixture("Layout/\(book.workbook)"))
            for sheet in book.sheets {
                let read = try #require(workbook.sheet(named: sheet.name))
                out.append(("\(book.workbook) \(sheet.name)", sheet, try XlsLayout(read, range: XlsRange(sheet.range), options: .unitedKingdom)))
            }
        }
        return out
    }

    @Test func columnsAreAsWideAsExcelMakesThem() throws {
        var wrong: [String] = []
        for (name, excel, layout) in try Self.layouts() {
            for (i, column) in excel.columns.enumerated() where i < layout.columns.count {
                let ours = layout.columns[i]
                if Double(ours.size) != column[0] || Double(ours.start) != column[1] {
                    wrong.append("\(name) column \(XlsCellReference.columnName(i)): excel \(column) ours [\(ours.size), \(ours.start)]")
                }
            }
        }
        for line in wrong { print("MM " + line) }
        #expect(wrong.isEmpty, "\(wrong.count) columns unlike Excel's")
    }

    @Test func rowsAreAsHighAsExcelMakesThem() throws {
        var wrong: [String] = []
        for (name, excel, layout) in try Self.layouts() where !excel.name.hasPrefix("Faces") {
            for (i, row) in excel.rows.enumerated() where i < layout.rows.count {
                let ours = layout.rows[i]
                if Double(ours.size) != row[0] {
                    wrong.append("\(name) row \(i + 1): excel \(row[0]) ours \(ours.size)")
                }
            }
        }
        for line in wrong { print("MM " + line) }
        #expect(wrong.isEmpty, "\(wrong.count) rows unlike Excel's")
    }

    /// Where Excel's text isn't what it draws: its picture of the sheet shows "#"s here.
    static let drawnOtherwise: Set<String> = ["LayoutCalibri.xlsx Formats C3", "LayoutHashes.xlsx Hashes I7",
                                                 "LayoutHashes.xlsx Hashes I8", "LayoutHashes.xlsx Hashes J3"]

    @Test func cellsShowWhatExcelShows() throws {
        var wrong: [String] = []
        for (name, excel, layout) in try Self.layouts() {
            var ours: [String: String] = [:]
            for cell in layout.cells where !cell.runs.isEmpty { ours[cell.reference.description] = cell.text }
            for (reference, text) in excel.cells {
                // Hidden places aren't laid out.
                if Self.drawnOtherwise.contains("\(name) \(reference)") { continue }
                let place = XlsCellReference(reference)!
                if layout.columns[place.column].size == 0 || layout.rows[place.row].size == 0 { continue }
                // A fill repeats as the column has room: Excel's text has it as wide as its column.
                guard let mine = ours[reference] else { wrong.append("\(name) \(reference): excel \(text.debugDescription), ours nothing"); continue }
                // Excel's text stops at a line break; a fill or stacked text is the text once.
                let firstLine = String(mine.split(separator: "\n", omittingEmptySubsequences: false).first ?? "")
                if firstLine == text || mine.replacingOccurrences(of: "\n", with: "") == text { continue }
                if !text.isEmpty, mine.count % text.count == 0, String(repeating: text, count: mine.count / text.count) == mine { continue }
                // A fill of spaces: Excel's text counts them by a measure of its own, not as it draws them (its
                // pictures have what follows a fill where ours is).
                func collapsed(_ s: String) -> String { s.replacingOccurrences(of: " {2,}", with: " ", options: .regularExpression) }
                if collapsed(mine) == collapsed(text) { continue }
                if !ExcelOracleTests.same(mine, text) && mine.trimmingCharacters(in: .whitespaces) != text.trimmingCharacters(in: .whitespaces) {
                    wrong.append("\(name) \(reference): excel \(text.debugDescription) ours \(mine.debugDescription)")
                }
            }
        }
        for line in wrong { print("MM " + line) }
        #expect(wrong.isEmpty, "\(wrong.count) cells unlike Excel's")
    }
}

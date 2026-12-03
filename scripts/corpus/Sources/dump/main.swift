import Foundation
import XlsKit

// Reads one workbook and writes what XlsKit makes of it as JSON: every cell's value, formula and text, each sheet's
// furniture. Exit 0 with {"error": …} when XlsKit refuses the file; a crash is the process dying.
let url = URL(fileURLWithPath: CommandLine.arguments[1])
var out: [String: Any] = [:]
do {
    let book = try XlsReader.read(url)
    var sheets: [[String: Any]] = []
    for sheet in book.sheets {
        var cells: [[Any]] = []
        for cell in sheet.cells {
            let value: Any
            switch cell.value {
            case .empty: value = NSNull()
            case .number(let n): value = ["n", n]
            case .text(let s): value = ["s", s]
            case .bool(let b): value = ["b", b]
            case .error(let e): value = ["e", e]
            }
            cells.append([cell.reference.description, value, cell.formula?.text ?? NSNull(), sheet.text(of: cell)])
        }
        _ = try? sheet.csv()
        // Laid out, drawn and written as HTML, up to a million places.
        if let layout = try? XlsLayout(sheet, limit: 1_000_000) { _ = layout.png(scale: 1); _ = layout.html() }
        sheets.append(["name": sheet.name, "state": sheet.state.rawValue, "kind": sheet.kind.rawValue, "cells": cells,
                       "merged": sheet.mergedCells.map(\.description), "comments": sheet.comments.count,
                       "tables": sheet.tables.map(\.name), "links": sheet.hyperlinks.count])
    }
    out = ["sheets": sheets, "names": book.definedNames.map { [$0.name, $0.formula, $0.sheet ?? -1] }, "date1904": book.date1904]
    // The same on demand, and written again unchanged.
    let lazy = try XlsReader.read(url, sheets: .onDemand)
    for sheet in lazy.sheets { _ = try sheet.loaded() }
    let again = try book.zip.rewritten(replacing: [])
    out["rewriteSame"] = again == (try Data(contentsOf: url))
    // DUMP_REWRITE=path keeps the rewritten zip, to see where it differs.
    if let keep = ProcessInfo.processInfo.environment["DUMP_REWRITE"] { try again.write(to: URL(fileURLWithPath: keep)) }
} catch {
    out = ["error": "\(error.localizedDescription)"]
}
let data = try JSONSerialization.data(withJSONObject: out, options: [])
FileHandle.standardOutput.write(data)

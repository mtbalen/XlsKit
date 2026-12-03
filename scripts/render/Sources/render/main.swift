import CoreText
import Foundation
import XlsKit

// render WORKBOOK OUT.png [--sheet NAME] [--range A1:F10] [--headings] [--fonts FOLDER] [--html OUT.html] [--uk]
// --fonts registers every font in a folder first: Excel's own (Calibri, Aptos) are inside Office, not the system.
var args = Array(CommandLine.arguments.dropFirst())
@MainActor func option(_ name: String) -> String? {
    guard let at = args.firstIndex(of: name), at + 1 < args.count else { return nil }
    defer { args.removeSubrange(at...at + 1) }
    return args[at + 1]
}
@MainActor func flag(_ name: String) -> Bool {
    guard let at = args.firstIndex(of: name) else { return false }
    args.remove(at: at)
    return true
}
let sheetName = option("--sheet"), rangeText = option("--range"), fonts = option("--fonts"), htmlOut = option("--html")
let headings = flag("--headings"), uk = flag("--uk")
guard args.count == 2 else {
    FileHandle.standardError.write(Data("usage: render WORKBOOK OUT.png [--sheet NAME] [--range A1:F10] [--headings] [--fonts FOLDER] [--html OUT.html] [--uk]\n".utf8))
    exit(2)
}
if let fonts {
    let urls = (try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: fonts), includingPropertiesForKeys: nil)) ?? []
    for url in urls where ["ttf", "otf", "ttc"].contains(url.pathExtension.lowercased()) {
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
    }
}
let book = try XlsReader.read(URL(fileURLWithPath: args[0]))
let sheet = sheetName.flatMap(book.sheet(named:)) ?? book.sheets[book.activeSheet]
let layout = try XlsLayout(sheet, range: rangeText.flatMap { XlsRange($0) }, options: uk ? .unitedKingdom : .init(),
                           headings: headings)
guard let png = layout.png() else { fatalError("nothing to draw") }
try png.write(to: URL(fileURLWithPath: args[1]))
if let htmlOut { try layout.html().write(toFile: htmlOut, atomically: true, encoding: .utf8) }
print("\(sheet.name) \(layout.range): \(Int(layout.size.width)) × \(Int(layout.size.height)) pt")

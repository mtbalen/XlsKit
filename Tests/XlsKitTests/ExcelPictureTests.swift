import CoreGraphics
import Foundation
import Testing
@testable import XlsKit

/// Where Poppler's pdftotext is, if it's installed: it reads the words of a PDF and where each starts.
enum PDFToText {
    static let path: String? = ["/opt/homebrew/bin/pdftotext", "/usr/local/bin/pdftotext", "/usr/bin/pdftotext"]
        .first { FileManager.default.isExecutableFile(atPath: $0) }
}

/// Drawings held to Excel's own: for the sheets `scripts/layout-oracle` asked Excel for the Mac to picture
/// (`Fixtures/Layout/*.pdf`, Copy Picture as shown on screen), ours drawn as a PDF too, and every word of Excel's
/// looked for in ours where Excel drew it. Needs Excel's fonts and pdftotext (Homebrew's poppler).
@Suite(.enabled(if: ExcelFonts.registered && PDFToText.path != nil, "needs Excel's fonts and pdftotext"))
struct ExcelPictureTests {
    struct Word { let text: String; let x: Double; let y: Double }

    static func words(_ pdf: URL, shift: Double = 0) throws -> [Word] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: PDFToText.path!)
        process.arguments = ["-bbox", pdf.path, "-"]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        let pattern = try NSRegularExpression(pattern: #"<word xMin="([\d.]+)" yMin="([\d.]+)" xMax="[\d.]+" yMax="[\d.]+">(.*?)</word>"#)
        return pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { match in
            func group(_ n: Int) -> String { String(text[Range(match.range(at: n), in: text)!]) }
            let word = group(3).replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&quot;", with: "\"")
            return Word(text: word, x: Double(group(1))! + shift, y: Double(group(2))! + shift)
        }
    }

    @Test func wordsAreDrawnWhereExcelDrawsThem() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("XlsKitPictures-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var placed = 0, total = 0
        var off: [String] = []
        // Turned text has its own test (ExcelTurnedTests): a turned word's box isn't where it starts.
        for (name, excel, layout) in try ExcelLayoutTests.layouts() where !name.hasPrefix("LayoutTurned") {
            guard let picture = excel.picture, let pdf = layout.pdf() else { continue }
            let mine = folder.appendingPathComponent(picture)
            try pdf.write(to: mine)
            // Excel's picture has the gridlines at its top and left edges: a point more on each.
            var pool = try Self.words(mine, shift: 1)
            for word in try Self.words(Made.fixture("Layout/\(picture)")) {
                total += 1
                let same = pool.indices.filter { pool[$0].text == word.text }
                guard let nearest = same.min(by: {
                    abs(pool[$0].x - word.x) + abs(pool[$0].y - word.y) < abs(pool[$1].x - word.x) + abs(pool[$1].y - word.y)
                }) else { off.append("\(name) \(word.text.debugDescription) at \(Int(word.x)),\(Int(word.y)): not ours"); continue }
                let ours = pool.remove(at: nearest)
                let dx = ours.x - word.x, dy = ours.y - word.y
                if abs(dx) < 0.1, abs(dy) < 0.1 { placed += 1 } else {
                    off.append("\(name) \(word.text.debugDescription) at \(Int(word.x)),\(Int(word.y)): ours by \(dx.rounded()), \(dy.rounded())")
                }
            }
        }
        for line in off { print("OFF " + line) }
        print("PLACED \(placed) of \(total)")
        // Turned text and the narrowest columns are near Excel's, not on it; the rest is where Excel has it.
        #expect(Double(placed) >= 0.97 * Double(total), "\(total - placed) of \(total) words drawn elsewhere than Excel draws them")
    }
}

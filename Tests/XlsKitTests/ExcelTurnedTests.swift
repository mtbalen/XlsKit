import CoreGraphics
import Foundation
import Testing
@testable import XlsKit

/// Turned text held to Excel's: where each run of text starts on the page, and at what angle, read from the content
/// of Excel's pictures (`Fixtures/Layout/LayoutTurned-*.pdf`: "Turned" at 17 angles, in six alignments, in three
/// fonts) and of ours. Word boxes can't say this: a turned word's box is its glyphs' outlines, cut up as a reader
/// pleases.
@Suite(.enabled(if: ExcelFonts.registered, "needs Excel's fonts, from Microsoft Excel.app"))
struct ExcelTurnedTests {
    struct Start { let angle: Int; let x: CGFloat; let y: CGFloat }

    /// Every run of text's start, from the top left of the page, and its angle in whole degrees.
    static func starts(_ data: Data) -> [Start] {
        guard let provider = CGDataProvider(data: data as CFData), let document = CGPDFDocument(provider),
              let page = document.page(at: 1) else { return [] }
        final class State {
            var ctm = CGAffineTransform.identity
            var stack: [CGAffineTransform] = []
            var tm: CGAffineTransform?
            var starts: [CGAffineTransform] = []
        }
        let state = State()
        let table = CGPDFOperatorTableCreate()!
        CGPDFOperatorTableSetCallback(table, "q") { _, info in
            let s = Unmanaged<State>.fromOpaque(info!).takeUnretainedValue(); s.stack.append(s.ctm)
        }
        CGPDFOperatorTableSetCallback(table, "Q") { _, info in
            let s = Unmanaged<State>.fromOpaque(info!).takeUnretainedValue(); s.ctm = s.stack.popLast() ?? s.ctm
        }
        CGPDFOperatorTableSetCallback(table, "cm") { scanner, info in
            let s = Unmanaged<State>.fromOpaque(info!).takeUnretainedValue()
            var v = [CGPDFReal](repeating: 0, count: 6)
            for i in (0..<6).reversed() { CGPDFScannerPopNumber(scanner, &v[i]) }
            s.ctm = CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5]).concatenating(s.ctm)
        }
        CGPDFOperatorTableSetCallback(table, "Tm") { scanner, info in
            let s = Unmanaged<State>.fromOpaque(info!).takeUnretainedValue()
            var v = [CGPDFReal](repeating: 0, count: 6)
            for i in (0..<6).reversed() { CGPDFScannerPopNumber(scanner, &v[i]) }
            s.tm = CGAffineTransform(a: v[0], b: v[1], c: v[2], d: v[3], tx: v[4], ty: v[5])
        }
        for op in ["TJ", "Tj"] {
            CGPDFOperatorTableSetCallback(table, op) { _, info in
                let s = Unmanaged<State>.fromOpaque(info!).takeUnretainedValue()
                if let tm = s.tm { s.starts.append(tm.concatenating(s.ctm)); s.tm = nil }
            }
        }
        let stream = CGPDFContentStreamCreateWithPage(page)
        let scanner = CGPDFScannerCreate(stream, table, Unmanaged.passUnretained(state).toOpaque())
        CGPDFScannerScan(scanner)
        let height = page.getBoxRect(.mediaBox).height
        return state.starts.map { m in
            Start(angle: Int((atan2(m.b, m.a) * 180 / .pi).rounded()), x: m.tx, y: height - m.ty)
        }
    }

    @Test func turnedTextStartsWhereExcelStartsIt() throws {
        var exact = 0, near = 0, total = 0
        var off: [String] = []
        for (name, excel, layout) in try ExcelLayoutTests.layouts() where name.hasPrefix("LayoutTurned") {
            guard let picture = excel.picture, let pdf = layout.pdf() else { continue }
            // Excel's picture has the gridlines at its top and left edges: a point more on each.
            let theirs = Self.starts(try Data(contentsOf: Made.fixture("Layout/\(picture)")))
                .filter { $0.angle != 0 }.map { Start(angle: $0.angle, x: $0.x - 1, y: $0.y - 1) }
            var ours = Self.starts(pdf).filter { $0.angle != 0 }
            for start in theirs {
                total += 1
                guard let i = ours.indices.filter({ ours[$0].angle == start.angle })
                    .min(by: { hypot(ours[$0].x - start.x, ours[$0].y - start.y) < hypot(ours[$1].x - start.x, ours[$1].y - start.y) })
                else { off.append("\(name) \(start.angle)° at \(start.x),\(start.y): not ours"); continue }
                let mine = ours.remove(at: i)
                let d = max(abs(mine.x - start.x), abs(mine.y - start.y))
                if d < 0.01 { exact += 1 } else if d < 2.01 { near += 1 } else {
                    off.append("\(name) \(start.angle)° at \(Int(start.x)),\(Int(start.y)): ours by \(mine.x - start.x), \(mine.y - start.y)")
                }
            }
        }
        for line in off { print("TURNED " + line) }
        print("TURNED \(exact) exact, \(near) within two points, of \(total)")
        // Bottom-aligned, centred, right-aligned and indented turned text starts where Excel starts it; top-aligned
        // and middle-aligned text can be a point out (once, two).
        #expect(off.isEmpty)
        #expect(total == 306 && Double(exact) >= 0.85 * Double(total), "\(exact) of \(total) turned runs start where Excel's do")
    }
}

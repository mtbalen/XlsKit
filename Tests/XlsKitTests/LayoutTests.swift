import CoreGraphics
import Foundation
import Testing
@testable import XlsKit

@Suite struct LayoutTests {
    static func sheet(_ xml: String, strings: [String]? = nil, styles: String? = nil) throws -> XlsSheet {
        try Made.read(Made.xlsx([Made.Sheet(name: "S", xml: xml)], strings: strings, styles: styles)).sheets[0]
    }

    /// A styles part from parts given: fonts, fills, borders and cell formats (each list without its wrapper).
    static func styles(numFmts: String = "", fonts: [String] = ["<font><sz val=\"11\"/><name val=\"Calibri\"/></font>"],
                       fills: [String] = [], borders: [String] = [], xfs: [String]) -> String {
        let allFills = ["<fill><patternFill patternType=\"none\"/></fill>", "<fill><patternFill patternType=\"gray125\"/></fill>"] + fills
        let allBorders = ["<border><left/><right/><top/><bottom/><diagonal/></border>"] + borders
        return (numFmts.isEmpty ? "" : "<numFmts>\(numFmts)</numFmts>")
            + "<fonts count=\"\(fonts.count)\">\(fonts.joined())</fonts>"
            + "<fills count=\"\(allFills.count)\">\(allFills.joined())</fills>"
            + "<borders count=\"\(allBorders.count)\">\(allBorders.joined())</borders>"
            + "<cellXfs count=\"\(xfs.count + 1)\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/>\(xfs.joined())</cellXfs>"
    }

    /// The digit width Excel for Windows measures columns by, in whole pixels, for Calibri 11.
    static var digit: CGFloat {
        var measure = Measure()
        return (measure.width("0", XlsLayout.Font(name: "Calibri", size: 11)) / 0.75).rounded()
    }

    @Test func columnsAndRowsAreSizedAsExcelSizesThem() throws {
        let xml = """
            <sheetFormatPr defaultRowHeight="15"/><cols><col min="2" max="2" width="20" customWidth="1"/>\
            <col min="3" max="3" width="9" hidden="1"/></cols>\
            \(Made.sheetData([[("A1", "", "<v>1</v>"), ("D1", "", "<v>2</v>")]]))
            """.replacingOccurrences(of: "<sheetData><row r=\"1\">", with: "<sheetData><row r=\"1\" ht=\"30\" customHeight=\"1\">")
        let sheet = try Self.sheet(xml + "<sheetData><row r=\"2\"><c r=\"A2\"><v>3</v></c></row></sheetData>"
            .replacingOccurrences(of: "<sheetData>", with: "").replacingOccurrences(of: "</sheetData>", with: ""))
        let layout = try XlsLayout(sheet, excel: .windows)
        let d = Self.digit
        #expect(layout.range.description == "A1:D2")
        #expect(layout.columns.map(\.index) == [0, 1, 2, 3])
        // Windows' default: eight digits and padding, rounded up to a multiple of 8 pixels, at 0.75 points a pixel.
        #expect(layout.columns[0].size == ((8 * d + 5) / 8).rounded(.up) * 8 * 0.75)
        #expect(layout.columns[1].size == XlsLayout.pixels(width: 20, digit: d) * 0.75)
        // The Mac's: a point a pixel, and Calibri 11's digit 6 points, as Excel for the Mac makes them.
        let mac = try XlsLayout(sheet)
        #expect(mac.columns.map(\.size) == [65, 120, 0, 65])
        #expect(layout.columns[2].size == 0)                                    // hidden
        #expect(layout.columns[3].start == layout.columns[0].size + layout.columns[1].size)
        #expect(layout.rows.map(\.size) == [30, 15])
        #expect(layout.size == CGSize(width: layout.columns[3].start + layout.columns[3].size, height: 45))
    }

    @Test func generalAlignsByWhatACellHolds() throws {
        let layout = try XlsLayout(Self.sheet(Made.sheetData([[("A1", "", "<v>12</v>"), ("B1", "t=\"inlineStr\"", "<is><t>Hi</t></is>"),
                                                               ("C1", "t=\"b\"", "<v>1</v>"), ("D1", "t=\"e\"", "<v>#N/A</v>")]])))
        #expect(layout.cells.map(\.horizontal) == [.right, .left, .center, .center])
        #expect(layout.cells.map(\.text) == ["12", "Hi", "TRUE", "#N/A"])
        #expect(layout.cells.allSatisfy { $0.vertical == .bottom })
    }

    @Test func textSpillsOverEmptyCellsButNotOverValues() throws {
        let long = String(repeating: "Wide text ", count: 6)
        let layout = try XlsLayout(Self.sheet(Made.sheetData([
            [("A1", "t=\"inlineStr\"", "<is><t>\(long)</t></is>"), ("E1", "", "<v>1</v>")],
            [("A2", "t=\"inlineStr\"", "<is><t>\(long)</t></is>"), ("B2", "", "<v>1</v>")],
        ])))
        let a1 = try #require(layout.cells.first { $0.reference.description == "A1" })
        let a2 = try #require(layout.cells.first { $0.reference.description == "A2" })
        #expect(a1.textFrame.width > a1.frame.width)
        #expect(a1.textFrame.maxX <= layout.columns[4].start)                 // stops before E1's value
        #expect(a2.textFrame == a2.frame)
        // No gridline under the spilled text in row 1, but one between A2 and B2.
        let underSpill = layout.gridLines.contains { $0.from.x == a1.frame.maxX && $0.from.y <= a1.frame.minY && $0.to.y >= a1.frame.maxY }
        #expect(!underSpill)
        #expect(layout.gridLines.contains { $0.from.x == a2.frame.maxX && $0.from.y <= a2.frame.minY && $0.to.y >= a2.frame.maxY })
    }

    @Test func aNumberTooWideIsHashes() throws {
        let xml = "<cols><col min=\"1\" max=\"1\" width=\"3\" customWidth=\"1\"/></cols>"
            + Made.sheetData([[("A1", "s=\"1\"", "<v>123456789</v>")]])
        let layout = try XlsLayout(Self.sheet(xml, styles: Self.styles(numFmts: "<numFmt numFmtId=\"164\" formatCode=\"#,##0.00\"/>",
                                                                      xfs: ["<xf numFmtId=\"164\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/>"])))
        let text = try #require(layout.cells.first?.text)
        #expect(!text.isEmpty && text.allSatisfy { $0 == "#" })
    }

    @Test func generalShowsFewerDigitsInANarrowColumn() throws {
        // Excel's standard 8.43 characters: π as 3.14159, as Excel shows it at that width.
        let width = 8.43
        let xml = "<cols><col min=\"1\" max=\"1\" width=\"\(width)\" customWidth=\"1\"/></cols>"
            + Made.sheetData([[("A1", "", "<v>3.14159265358979</v>")]])
        #expect(try XlsLayout(Self.sheet(xml)).cells.first?.text == "3.14159")
    }

    @Test func formatColoursAndFills() throws {
        let numFmts = "<numFmt numFmtId=\"164\" formatCode=\"#,##0;[Red]-#,##0\"/><numFmt numFmtId=\"165\" formatCode=\"_-£* #,##0_-\"/>"
        let styles = Self.styles(numFmts: numFmts, xfs: ["<xf numFmtId=\"164\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/>",
                                                         "<xf numFmtId=\"165\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/>"])
        let xml = "<cols><col min=\"1\" max=\"2\" width=\"14\" customWidth=\"1\"/></cols>"
            + Made.sheetData([[("A1", "s=\"1\"", "<v>-5</v>"), ("B1", "s=\"2\"", "<v>1500</v>"), ("C1", "s=\"1\"", "<v>5</v>")]])
        let cells = try XlsLayout(Self.sheet(xml, styles: styles)).cells
        #expect(cells[0].runs.first?.font.color == 0xFF0000)
        #expect(cells[0].text == "-5")
        #expect(cells[2].runs.first?.font.color == 0)
        // The fill spreads the £ to the left, the number to the right.
        let spread = cells[1].text
        #expect(spread.hasPrefix(" £   ") && spread.hasSuffix("1,500 "))
        #expect(cells[1].horizontal == .left)
        #expect(cells[1].fillAt?.offset == 2)
    }

    @Test func fontsFillsAndBordersComeFromTheStyle() throws {
        let styles = Self.styles(
            fonts: ["<font><sz val=\"11\"/><name val=\"Calibri\"/></font>",
                    "<font><b/><i/><u val=\"double\"/><strike/><sz val=\"14\"/><color rgb=\"FF00B050\"/><name val=\"Arial\"/></font>"],
            fills: ["<fill><patternFill patternType=\"solid\"><fgColor rgb=\"FFFFFF00\"/></patternFill></fill>"],
            borders: ["<border><left/><right/><top/><bottom style=\"double\"><color rgb=\"FF0000FF\"/></bottom><diagonal/></border>"],
            xfs: ["<xf numFmtId=\"0\" fontId=\"1\" fillId=\"2\" borderId=\"1\"><alignment horizontal=\"center\" vertical=\"top\" wrapText=\"1\" indent=\"2\"/></xf>"])
        let layout = try XlsLayout(Self.sheet(Made.sheetData([[("B2", "s=\"1\" t=\"inlineStr\"", "<is><t>Hello</t></is>")]]), styles: styles))
        let cell = try #require(layout.cells.first)
        let font = try #require(cell.runs.first?.font)
        #expect(font == XlsLayout.Font(name: "Arial", size: 14, bold: true, italic: true, underline: .double, strike: true, color: 0x00B050))
        #expect(cell.fill == 0xFFFF00)
        #expect(cell.horizontal == .center && cell.vertical == .top && cell.wraps)
        #expect(cell.indent > 0)
        #expect(layout.borders.count == 1)
        let line = try #require(layout.borders.first)
        #expect(line.style == "double" && line.color == 0x0000FF)
        #expect(line.from.y == cell.frame.maxY && line.to.y == cell.frame.maxY)
        // No gridlines round a filled cell.
        #expect(!layout.gridLines.contains { $0.from.x == cell.frame.maxX && $0.from.y <= cell.frame.minY && $0.to.y >= cell.frame.maxY })
    }

    @Test func aMergedBlockIsOneBoxWithItsOuterBorders() throws {
        let styles = Self.styles(borders: ["<border><left style=\"thin\"/><right style=\"thin\"/><top style=\"thin\"/><bottom style=\"thin\"/><diagonal/></border>"],
                                 xfs: ["<xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"1\"/>"])
        let row = [("A1", "s=\"1\" t=\"inlineStr\"", "<is><t>Title</t></is>"), ("B1", "s=\"1\"", ""), ("C1", "s=\"1\"", "")]
        let layout = try XlsLayout(Self.sheet(Made.sheetData([row]) + "<mergeCells count=\"1\"><mergeCell ref=\"A1:C1\"/></mergeCells>", styles: styles))
        let title = try #require(layout.cells.first)
        #expect(layout.cells.count == 1)
        #expect(title.frame.width == layout.columns[0].size * 3)
        // Top and bottom of each of the three, the left of A1 and the right of C1: not between them.
        #expect(layout.borders.count == 8)
        #expect(!layout.borders.contains { $0.from.x == $0.to.x && $0.from.x == layout.columns[1].start })
        #expect(!layout.gridLines.contains { $0.from.x == layout.columns[1].start && $0.from.y < title.frame.maxY })
    }

    @Test func richTextKeepsItsRuns() throws {
        let rich = "<r><t xml:space=\"preserve\">Status: </t></r><r><rPr><b/><color rgb=\"FFC00000\"/><sz val=\"11\"/><rFont val=\"Calibri\"/></rPr><t>late</t></r>"
        let layout = try XlsLayout(Self.sheet(Made.sheetData([[("A1", "t=\"s\"", "<v>0</v>")]]), strings: [rich]))
        let runs = try #require(layout.cells.first?.runs)
        #expect(runs.map(\.text) == ["Status: ", "late"])
        #expect(runs[1].font.bold && runs[1].font.color == 0xC00000)
        #expect(!runs[0].font.bold)
    }

    @Test func placesAreFoundByPoint() throws {
        let layout = try XlsLayout(Self.sheet(Made.sheetData([[("A1", "", "<v>1</v>")], [("C3", "", "<v>2</v>")]])), headings: true)
        #expect(layout.headings.width > 0 && layout.headings.height > 0)
        #expect(layout.columns[0].start == layout.headings.width)
        let middle = try #require(layout.frame(of: XlsCellReference("B2")!))
        #expect(layout.reference(at: CGPoint(x: middle.midX, y: middle.midY))?.description == "B2")
        #expect(layout.reference(at: CGPoint(x: 1, y: 1)) == nil)
        #expect(layout.frame(of: XlsCellReference("Z9")!) == nil)
    }

    @Test func pictureAndPage() throws {
        let layout = try XlsLayout(Self.sheet(Made.sheetData([[("A1", "t=\"inlineStr\"", "<is><t>a &lt;b&gt; &amp; c</t></is>")]])), headings: true)
        let png = try #require(layout.png())
        #expect(png.starts(with: [0x89, 0x50, 0x4E, 0x47]))
        let html = layout.html()
        #expect(html.hasPrefix("<!DOCTYPE html>"))
        #expect(html.contains("a &lt;b&gt; &amp; c"))
        #expect(!layout.html(page: false).contains("<html>"))
    }

    /// Part of a sheet drawn alone is the same as that part of the whole: what reaches into it is drawn, borders,
    /// spilled text and the headings too.
    @Test func partOfASheetIsDrawnAsTheWhole() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("docs/Example.xlsx")
        let layout = try XlsLayout(XlsReader.read(url).sheets[0], options: .unitedKingdom, headings: true)
        let width = Int(layout.size.width.rounded(.up)), height = Int(layout.size.height.rounded(.up))
        func pixels(_ rect: CGRect?) throws -> [UInt8] {
            let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                                 bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            layout.draw(in: context, rect: rect)
            return Array(UnsafeBufferPointer(start: context.data!.assumingMemoryBound(to: UInt8.self), count: width * height * 4))
        }
        let part = CGRect(x: 40, y: 30, width: CGFloat(width) / 2, height: CGFloat(height) / 2)
        let whole = try pixels(nil), drawn = try pixels(part)
        var differ = 0, inside = 0
        // The bitmap's rows run from its top, as the layout's y does.
        for y in Int(part.minY)..<Int(part.maxY) {
            for x in Int(part.minX)..<Int(part.maxX) {
                inside += 1
                let i = (y * width + x) * 4
                if whole[i..<i + 4] != drawn[i..<i + 4] { differ += 1 }
            }
        }
        #expect(inside > 1000 && differ == 0)
        // Outside it, nothing is drawn.
        #expect(drawn[0..<4] == [255, 255, 255, 255] && whole[0..<4] != drawn[0..<4])
    }

    @Test func aBlockTooBigThrows() throws {
        let sheet = try Self.sheet(Made.sheetData([[("A1", "", "<v>1</v>")], [("XFD1048576", "", "<v>2</v>")]]))
        #expect(throws: XlsError.self) { try XlsLayout(sheet) }
        #expect(try XlsLayout(sheet, range: XlsRange("A1:B2")).cells.count == 1)
    }

    @Test func theExampleWorkbookLaysOut() throws {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("docs/Example.xlsx")
        let sheet = try XlsReader.read(url).sheets[0]
        let layout = try XlsLayout(sheet, options: .unitedKingdom)
        #expect(layout.range.description == "A1:F14")
        let title = try #require(layout.cells.first)
        #expect(title.text == "Riverside building: costs to date" && title.fill == 0x1F3864)
        #expect(title.frame.width == layout.size.width)
        #expect(layout.cells.first { $0.reference.description == "E6" }?.runs.first?.font.color == 0xFF0000)
        #expect(layout.cells.first { $0.reference.description == "D6" }?.hasComment == true)
    }
}

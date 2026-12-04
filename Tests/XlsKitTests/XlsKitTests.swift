import Foundation
import Testing
@testable import XlsKit

@Suite struct WorkbookTests {
    static let rel = Made.rel

    @Test func sheetsNamesAndValues() throws {
        let data = Made.xlsx([
            Made.Sheet(name: "Costs", xml: Made.sheetData([
                [("A1", "t=\"s\"", "<v>0</v>"), ("B1", "t=\"s\"", "<v>1</v>")],
                [("A2", "t=\"s\"", "<v>2</v>"), ("B2", "", "<v>1234.5</v>"), ("C2", "t=\"b\"", "<v>1</v>"),
                 ("D2", "t=\"e\"", "<v>#DIV/0!</v>"), ("E2", "t=\"inlineStr\"", "<is><t>inline</t></is>")],
                [("A3", "s=\"1\"", "<v>45000</v>"), ("B3", "t=\"str\"", "<f>A2&amp;\"!\"</f><v>Rent!</v>"), ("C3", "s=\"1\"", "")],
            ])),
            Made.Sheet(name: "Hidden", xml: "<sheetData/>", state: "hidden"),
        ], strings: ["Item", "Amount", "Rent"], styles: Made.styles(formats: ["d mmm yyyy"]),
           workbook: "<workbookPr date1904=\"0\"/><bookViews><workbookView activeTab=\"1\"/></bookViews>",
           names: "<definedName name=\"Total\">Costs!$B$2</definedName><definedName name=\"_xlnm.Print_Area\" localSheetId=\"0\" hidden=\"1\">Costs!$A$1:$E$3</definedName>")
        let book = try Made.read(data)
        #expect(book.sheets.map(\.name) == ["Costs", "Hidden"])
        #expect(book.sheets[1].state == .hidden)
        #expect(book.activeSheet == 1)
        #expect(book.definedNames.map(\.name) == ["Total", "_xlnm.Print_Area"])
        #expect(book.definedNames[1].sheet == 0)
        #expect(book.definedNames[1].hidden)
        #expect(book.definedNames[0].formula == "Costs!$B$2")

        let sheet = try #require(book.sheet(named: "costs"))
        #expect(sheet["A1"]?.value == .text("Item"))
        #expect(sheet["B2"]?.value == .number(1234.5))
        #expect(sheet["C2"]?.value == .bool(true))
        #expect(sheet["D2"]?.value == .error("#DIV/0!"))
        #expect(sheet["E2"]?.value == .text("inline"))
        #expect(sheet["B3"]?.value == .text("Rent!"))
        #expect(sheet["B3"]?.formula == XlsFormula(text: "A2&\"!\"", kind: .normal))
        #expect(sheet["C3"]?.value == .empty)
        #expect(sheet["Z9"] == nil)
        #expect(sheet.text(at: XlsCellReference("A3")!) == "15 Mar 2023")
        #expect(sheet.date(of: sheet["A3"]!) == ISO8601DateFormatter().date(from: "2023-03-15T00:00:00Z"))
        #expect(sheet.date(of: sheet["B2"]!) == nil)
        #expect(sheet.usedRange?.description == "A1:E3")
        #expect(try sheet.grid() == [["Item", "Amount", "", "", ""],
                                 ["Rent", "1234.5", "TRUE", "#DIV/0!", "inline"],
                                 ["15 Mar 2023", "Rent!", "", "", ""]])
        #expect(try sheet.csv() == "Item,Amount,,,\r\nRent,1234.5,TRUE,#DIV/0!,inline\r\n15 Mar 2023,Rent!,,,\r\n")
    }

    @Test func builtInShortDateFollowsOptions() throws {
        let styles = """
            <cellXfs count="3"><xf numFmtId="0"/><xf numFmtId="14"/><xf numFmtId="22"/></cellXfs>
            """
        let data = Made.xlsx([Made.Sheet(name: "S", xml: Made.sheetData([
            [("A1", "s=\"1\"", "<v>45000</v>"), ("B1", "s=\"2\"", "<v>45000.25</v>")]]))], styles: styles)
        let sheet = try Made.read(data).sheets[0]
        #expect(sheet.text(at: XlsCellReference("A1")!) == "3/15/2023")
        #expect(sheet.text(at: XlsCellReference("A1")!, options: .unitedKingdom) == "15/03/2023")
        #expect(sheet.text(at: XlsCellReference("B1")!, options: .unitedKingdom) == "15/03/2023 06:00")
    }

    @Test func sharedFormulasAreExpanded() throws {
        let data = Made.xlsx([Made.Sheet(name: "S", xml: Made.sheetData([
            [("C1", "", "<f t=\"shared\" ref=\"C1:D3\" si=\"0\">A1*$B$1+B1</f><v>1</v>"), ("D1", "", "<f t=\"shared\" si=\"0\"/><v>2</v>")],
            [("C2", "", "<f t=\"shared\" si=\"0\"/><v>3</v>"), ("E2", "", "<f t=\"array\" ref=\"E2:E4\">A2:A4*2</f><v>4</v>")],
            [("D3", "", "<f t=\"shared\" si=\"0\"/><v>5</v>"), ("F3", "", "<f t=\"shared\" si=\"9\"/><v>6</v>")],
        ]))])
        let sheet = try Made.read(data).sheets[0]
        #expect(sheet["C1"]?.formula?.text == "A1*$B$1+B1")
        #expect(sheet["D1"]?.formula?.text == "B1*$B$1+C1")
        #expect(sheet["C2"]?.formula?.text == "A2*$B$1+B2")
        #expect(sheet["D3"]?.formula == XlsFormula(text: "B3*$B$1+C3", kind: .shared))
        #expect(sheet["E2"]?.formula == XlsFormula(text: "A2:A4*2", kind: .array(XlsRange("E2:E4")!)))
        // A shared formula whose first cell isn't there has no formula to give: its value stays.
        #expect(sheet["F3"]?.formula == nil)
        #expect(sheet["F3"]?.value == .number(6))
    }

    @Test func sheetFurniture() throws {
        let xml = """
            <sheetPr><tabColor rgb="FFFF0000"/></sheetPr><dimension ref="A1:C3"/>\
            <sheetViews><sheetView showGridLines="0" workbookViewId="0"><pane xSplit="1" ySplit="2" topLeftCell="B3" state="frozen"/></sheetView></sheetViews>\
            <sheetFormatPr defaultRowHeight="15"/>\
            <cols><col min="1" max="2" width="20.5" customWidth="1"/><col min="3" max="3" width="9" hidden="1"/></cols>\
            <sheetData><row r="1" ht="30" customHeight="1"><c r="A1"><v>1</v></c></row><row r="2" hidden="1"><c r="B2"><v>2</v></c></row></sheetData>\
            <mergeCells count="1"><mergeCell ref="A1:B1"/></mergeCells>\
            <hyperlinks><hyperlink ref="A1" r:id="rIdL" tooltip="Go"/><hyperlink ref="B2" location="Other!A1" display="Other"/></hyperlinks>
            """
        let data = Made.xlsx([Made.Sheet(name: "S", xml: xml, links: [("rIdL", "https://example.com/a?b=1&amp;c=2")])])
        let sheet = try Made.read(data).sheets[0]
        #expect(sheet.tabColor?.argb == 0xFFFF_0000)
        #expect(sheet.dimension?.description == "A1:C3")
        #expect(!sheet.showsGridLines)
        #expect(sheet.frozenRows == 2 && sheet.frozenColumns == 1)
        #expect(sheet.defaultRowHeight == 15)
        #expect(sheet.columns.map(\.columns) == [0...1, 2...2])
        #expect(sheet.columns[0].width == 20.5)
        #expect(sheet.columns[1].hidden)
        #expect(sheet.row(0)?.height == 30)
        #expect(sheet.row(1)?.hidden == true)
        #expect(sheet.mergedRange(containing: XlsCellReference("B1")!)?.description == "A1:B1")
        #expect(sheet.hyperlink(at: XlsCellReference("A1")!)?.target == "https://example.com/a?b=1&c=2")
        #expect(sheet.hyperlink(at: XlsCellReference("A1")!)?.tooltip == "Go")
        #expect(sheet.hyperlink(at: XlsCellReference("B2")!)?.location == "Other!A1")
    }

    @Test func richTextAndEscapes() throws {
        let rich = "<r><rPr><b/><sz val=\"11\"/><color rgb=\"FFFF0000\"/><rFont val=\"Calibri\"/></rPr><t>Bold</t></r><r><t xml:space=\"preserve\"> plain</t></r><rPh sb=\"0\" eb=\"1\"><t>ふり</t></rPh>"
        let data = Made.xlsx([Made.Sheet(name: "S", xml: Made.sheetData([
            [("A1", "t=\"s\"", "<v>0</v>")], [("A2", "t=\"s\"", "<v>1</v>")], [("A3", "t=\"s\"", "<v>2</v>")]]))],
            strings: [rich, "line_x000D_one_x005F_x000D_", "  spaced  "])
        let sheet = try Made.read(data).sheets[0]
        #expect(sheet["A1"]?.value == .text("Bold plain"))
        let runs = try #require(sheet["A1"]?.richText?.runs)
        #expect(runs.map(\.text) == ["Bold", " plain"])
        #expect(runs[0].font?.bold == true)
        #expect(runs[0].font?.color?.argb == 0xFFFF_0000)
        #expect(runs[1].font == nil)
        #expect(sheet["A2"]?.value == .text("line\rone_x000D_"))
        #expect(sheet["A2"]?.richText == nil)
        #expect(sheet["A3"]?.value == .text("  spaced  "))
    }

    @Test func styles() throws {
        let styles = """
            <fonts count="2"><font><sz val="11"/><name val="Calibri"/></font><font><b/><i val="0"/><u/><sz val="14"/><color theme="4" tint="0.39997558519241921"/><name val="Arial"/></font></fonts>\
            <fills count="3"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill><fill><patternFill patternType="solid"><fgColor indexed="10"/><bgColor indexed="64"/></patternFill></fill></fills>\
            <borders count="2"><border><left/><right/><top/><bottom/><diagonal/></border><border><left style="thin"><color auto="1"/></left><right/><top/><bottom style="double"><color rgb="FF0000FF"/></bottom><diagonal/></border></borders>\
            <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>\
            <cellXfs count="2"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="4" fontId="1" fillId="2" borderId="1" xfId="0" applyAlignment="1"><alignment horizontal="center" vertical="top" wrapText="1" indent="2"/><protection locked="0"/></xf></cellXfs>\
            <dxfs count="1"><dxf><font><b/></font><fill><patternFill><bgColor rgb="FFFFC7CE"/></patternFill></fill></dxf></dxfs>
            """
        let theme = """
            <a:theme xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" name="Office"><a:themeElements><a:clrScheme name="Office">\
            <a:dk1><a:sysClr val="windowText" lastClr="000000"/></a:dk1><a:lt1><a:sysClr val="window" lastClr="FFFFFF"/></a:lt1>\
            <a:dk2><a:srgbClr val="44546A"/></a:dk2><a:lt2><a:srgbClr val="E7E6E6"/></a:lt2><a:accent1><a:srgbClr val="4472C4"/></a:accent1>\
            <a:accent2><a:srgbClr val="ED7D31"/></a:accent2><a:accent3><a:srgbClr val="A5A5A5"/></a:accent3><a:accent4><a:srgbClr val="FFC000"/></a:accent4>\
            <a:accent5><a:srgbClr val="5B9BD5"/></a:accent5><a:accent6><a:srgbClr val="70AD47"/></a:accent6><a:hlink><a:srgbClr val="0563C1"/></a:hlink>\
            <a:folHlink><a:srgbClr val="954F72"/></a:folHlink></a:clrScheme></a:themeElements></a:theme>
            """
        let data = Made.xlsx([Made.Sheet(name: "S", xml: Made.sheetData([[("A1", "s=\"1\"", "<v>1234.5</v>")]]))],
                             styles: styles, theme: theme)
        let book = try Made.read(data)
        let s = book.styles
        #expect(s.fonts.count == 2)
        #expect(s.fills.count == 3)
        #expect(s.borders.count == 2)
        #expect(s.cellFormats.count == 2)
        let font = try #require(s.font(forStyle: 1))
        #expect(font.bold && !font.italic && font.underline == "single" && font.size == 14 && font.name == "Arial")
        #expect(s.fill(forStyle: 1)?.pattern == "solid")
        #expect(book.rgb(s.fill(forStyle: 1)!.foreground!) == 0xFF0000)
        #expect(s.border(forStyle: 1)?.left?.style == "thin")
        #expect(s.border(forStyle: 1)?.bottom?.style == "double")
        #expect(s.border(forStyle: 1)?.top == nil)
        let format = s.cellFormats[1]
        #expect(format.alignment.horizontal == "center" && format.alignment.vertical == "top" && format.alignment.wrapText)
        #expect(format.alignment.indent == 2 && !format.locked)
        #expect(book.themeColors.count == 12)
        // Tints within two units of each channel of what Excel's palette shows (accent 1 lighter 40%, 8EA9DB, and so on;
        // greys exactly): Excel's own arithmetic isn't one that gives every swatch.
        func near(_ a: UInt32?, _ b: UInt32) -> Bool {
            guard let a else { return false }
            return [16, 8, 0].allSatisfy { abs(Int(a >> $0 & 0xFF) - Int(b >> $0 & 0xFF)) <= 2 }
        }
        #expect(near(book.rgb(font.color!), 0x8EA9DB))
        let swatches: [(Int, Double, UInt32)] = [(4, 0.79998168889431442, 0xD9E1F2), (4, -0.249977111117893, 0x305496),
            (5, 0.59999389629810485, 0xF8CBAD), (0, -0.14999847407452621, 0xD9D9D9), (1, 0.249977111117893, 0x404040),
            (0, -0.499984740745262, 0x808080), (9, 0.79998168889431442, 0xE2EFDA)]
        for (theme, tint, expected) in swatches {
            #expect(near(book.rgb(XlsColor(theme: theme, tint: tint)), expected), "theme \(theme) tint \(tint)")
        }
        #expect(book.rgb(XlsColor(theme: 0)) == 0xFFFFFF)
        #expect(book.rgb(XlsColor(theme: 1)) == 0x000000)
        #expect(book.sheets[0].text(at: XlsCellReference("A1")!) == "1,234.50")
    }

    @Test func commentsNotesAndThreads() throws {
        let notes = """
            <comments xmlns="\(Made.main)"><authors><author>Ann</author><author>tc={1}</author></authors><commentList>\
            <comment ref="A1" authorId="0"><text><r><rPr><b/></rPr><t>Ann:</t></r><r><t xml:space="preserve"> check this</t></r></text></comment>\
            <comment ref="B2" authorId="1"><text><t>[Threaded comment] Your version of Excel...</t></text></comment></commentList></comments>
            """
        let threaded = """
            <ThreadedComments xmlns="http://schemas.microsoft.com/office/spreadsheetml/2018/threadedcomments">\
            <threadedComment ref="B2" dT="2024-05-01T10:30:12.34" personId="{P1}" id="{1}" done="1"><text>Is this right?</text></threadedComment>\
            <threadedComment ref="B2" dT="2024-05-01T11:00:00.00" personId="{P2}" id="{2}" parentId="{1}"><text>Yes.</text></threadedComment>\
            </ThreadedComments>
            """
        let persons = """
            <personList xmlns="http://schemas.microsoft.com/office/spreadsheetml/2018/threadedcomments">\
            <person displayName="Bea" id="{P1}" userId="b" providerId="None"/><person displayName="Cal" id="{P2}" userId="c" providerId="None"/></personList>
            """
        let data = Made.xlsx([Made.Sheet(name: "S", xml: "<sheetData/>", parts: [
            ("comments1.xml", "\(Made.rel)/comments", notes),
            ("threadedComments/threadedComment1.xml", "http://schemas.microsoft.com/office/2017/10/relationships/threadedComment", threaded),
        ])], persons: persons)
        let sheet = try Made.read(data).sheets[0]
        #expect(sheet.comments.count == 2)
        let note = try #require(sheet.comment(at: XlsCellReference("A1")!))
        #expect(note.author == "Ann" && note.text == "Ann: check this" && !note.threaded)
        let thread = try #require(sheet.comment(at: XlsCellReference("B2")!))
        #expect(thread.threaded && thread.resolved && thread.author == "Bea" && thread.text == "Is this right?")
        let written = ISO8601DateFormatter().date(from: "2024-05-01T10:30:12Z")!.addingTimeInterval(0.34)
        #expect(abs(thread.date!.timeIntervalSince(written)) < 0.001)
        #expect(thread.replies.map(\.text) == ["Yes."])
        #expect(thread.replies.first?.author == "Cal")
    }

    @Test func tables() throws {
        let table = """
            <table xmlns="\(Made.main)" id="1" name="Table1" displayName="Costs" ref="A1:B4" totalsRowCount="1">\
            <autoFilter ref="A1:B3"/><tableColumns count="2"><tableColumn id="1" name="Item"/><tableColumn id="2" name="Amount_x000a_(£)"/></tableColumns></table>
            """
        let data = Made.xlsx([Made.Sheet(name: "S", xml: "<sheetData/>", parts: [("tables/table1.xml", "\(Made.rel)/table", table)])])
        let sheet = try Made.read(data).sheets[0]
        #expect(sheet.tables == [XlsTable(name: "Table1", displayName: "Costs", range: XlsRange("A1:B4")!,
                                          columnNames: ["Item", "Amount\n(£)"], headerRowCount: 1, totalsRowCount: 1)])
    }

    @Test func rowsAndCellsOutOfOrderOrUnnumbered() throws {
        let xml = """
            <sheetData><row r="3"><c r="B3"><v>3</v></c><c r="A3"><v>2</v></c></row><row r="1"><c><v>1</v></c><c><v>1.5</v></c></row>\
            <row><c><v>9</v></c></row><row r="3"><c r="C3"><v>4</v></c><c r="A3"><v>5</v></c></row></sheetData>
            """
        let sheet = try Made.read(Made.xlsx([Made.Sheet(name: "S", xml: xml)])).sheets[0]
        #expect(sheet.rows.map(\.index) == [0, 1, 2])
        #expect(sheet["B1"]?.value == .number(1.5))
        #expect(sheet["A2"]?.value == .number(9))
        #expect(sheet.rows[2].cells.map(\.reference.description) == ["A3", "B3", "C3"])
        #expect(sheet["A3"]?.value == .number(5))
    }

    @Test func prefixedAndStrictParts() throws {
        // The OpenXML SDK writes a prefix on every element; strict files use other namespaces. Both read alike.
        let xml = """
            <x:worksheet xmlns:x="http://purl.oclc.org/ooxml/spreadsheetml/main"><x:sheetData><x:row r="1">\
            <x:c r="A1" t="d"><x:v>2023-03-15T18:00:00</x:v></x:c><x:c r="B1" t="inlineStr"><x:is><x:t>Hi &amp; bye &#x263A;</x:t></x:is></x:c>\
            </x:row></x:sheetData></x:worksheet>
            """
        var data = Made.xlsx([Made.Sheet(name: "S", xml: "")])
        let zip = try ZipFile(data: data)
        data = try zip.rewritten(replacing: [("xl/worksheets/sheet1.xml", Data(xml.utf8))])
        let sheet = try Made.read(data).sheets[0]
        #expect(sheet["A1"]?.value == .number(45000.75))
        #expect(sheet["B1"]?.value == .text("Hi & bye ☺"))
    }

    @Test func isoDatesAndTimes() {
        #expect(SheetReader.isoSerial("2023-03-15T18:00:00", date1904: false) == 45000.75)
        #expect(SheetReader.isoSerial("2021-01-01", date1904: false) == 44197)
        // A time alone, as calamine's date_iso.xlsx has it: a fraction of a day.
        #expect(SheetReader.isoSerial("10:10:10", date1904: false) == 36610.0 / 86400)  // 10 h 10 min 10 s
        #expect(SheetReader.isoSerial("T06:00:00", date1904: false) == 0.25)
        #expect(SheetReader.isoSerial("1900-02-28", date1904: false) == 59)
        #expect(SheetReader.isoSerial("1900-03-01", date1904: false) == 61)
        #expect(SheetReader.isoSerial("soon", date1904: false) == nil)
    }

    @Test func onDemand() throws {
        let data = Made.xlsx([Made.Sheet(name: "A", xml: Made.sheetData([[("A1", "", "<v>1</v>")]])),
                              Made.Sheet(name: "B", xml: Made.sheetData([[("A1", "", "<v>2</v>")]]))])
        let book = try Made.read(data, sheets: .onDemand)
        #expect(book.sheets.allSatisfy { !$0.isLoaded && $0.rows.isEmpty })
        let b = try book.sheets[1].loaded()
        #expect(b.isLoaded && b["A1"]?.value == .number(2))
        #expect(try book.loaded().sheets.map { $0["A1"]?.value } == [.number(1), .number(2)])
    }

    @Test func forEachRowStreamsAndStops() throws {
        let rows = (1...5).map { [("A\($0)", "", "<v>\($0)</v>")] }
        let book = try Made.read(Made.xlsx([Made.Sheet(name: "A", xml: Made.sheetData(rows))]), sheets: .onDemand)
        var seen: [XlsValue] = []
        try book.sheets[0].forEachRow { row in
            seen.append(row.cells[0].value)
            return seen.count < 3
        }
        #expect(seen == [.number(1), .number(2), .number(3)])
        #expect(!book.sheets[0].isLoaded)
        var all = 0
        try book.sheets[0].loaded().forEachRow { _ in all += 1; return true }   // a loaded sheet gives the rows it holds
        #expect(all == 5)
    }

    @Test func rewritingKeepsUntouchedPartsByteForByte() throws {
        let data = Made.xlsx([Made.Sheet(name: "A", xml: Made.sheetData([[("A1", "", "<v>1</v>")]]))], strings: ["x"])
        let book = try Made.read(data)
        #expect(try book.zip.rewritten(replacing: []) == data)
        let changed = try book.zip.rewritten(replacing: [("xl/worksheets/sheet1.xml", Data("<worksheet xmlns=\"\(Made.main)\">\(Made.sheetData([[("A1", "", "<v>7</v>")]]))</worksheet>".utf8))])
        #expect(try Made.read(changed).sheets[0]["A1"]?.value == .number(7))
        let before = book.zip.members.first { $0.name == "xl/sharedStrings.xml" }!
        let again = try ZipFile(data: changed)
        let after = again.members.first { $0.name == "xl/sharedStrings.xml" }!
        #expect(book.zip.data[before.localRange] == again.data[after.localRange])
    }
}

@Suite struct HostileTests {
    func reason(_ data: Data) -> String? {
        do { _ = try XlsReader.read(data); return nil } catch let XlsError.unreadable(why) { return why } catch { return "\(error)" }
    }

    @Test func notWorkbooks() {
        #expect(reason(Data("hello".utf8))?.contains("isn't an Excel workbook") == true)
        #expect(reason(Data([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1] + [UInt8](repeating: 0, count: 600)))?.contains(".xls") == true)
        #expect(reason(ZipFile.make([("a.txt", Data("a".utf8))]))?.contains("no workbook") == true)
    }

    @Test func backslashesInPartNamesAreFolders() throws {
        // As some writers have it (Apache POI's 49609.xlsx, calamine's backward_slash_part_name.xlsx).
        let base = try ZipFile(data: Made.xlsx([Made.Sheet(name: "S", xml: Made.sheetData([[("A1", "", "<v>7</v>")]]))]))
        let members = try base.members.map { ($0.name.replacingOccurrences(of: "/", with: "\\"), try base.read($0.name)!) }
        let data = ZipFile.make(members)
        #expect(try XlsReader.read(data).sheets[0]["A1"]?.value == .number(7))
        // Written again, the names stay as they were.
        #expect(try ZipFile(data: data).rewritten(replacing: []) == data)
        #expect(reason(ZipFile.make([("xl\\..\\..\\evil", Data())]))?.contains("isn't allowed") == true)
    }

    @Test func membersOutOfDirectoryOrderAreWrittenAgainAsTheyWere() throws {
        // Apache POI's 47889.xlsx: the members lie in the file in an order unlike the directory's.
        let original = Made.xlsx([Made.Sheet(name: "S", xml: Made.sheetData([[("A1", "", "<v>3</v>")]]))])
        let zip = try ZipFile(data: original)
        // The members' bodies written last first; the directory left in its own order.
        var body = Data()
        var offsets = [Int](repeating: 0, count: zip.members.count)
        for i in zip.members.indices.reversed() {
            offsets[i] = body.count
            body.append(original[zip.members[i].localRange])
        }
        var directory = Data()
        for (i, member) in zip.members.enumerated() {
            var central = member.central
            central.replaceSubrange(42 ..< 46, with: le32(UInt32(offsets[i])))
            directory.append(central)
        }
        let n = UInt16(zip.members.count)
        var shuffled = body
        shuffled.append(directory)
        shuffled.append(le32(0x0605_4B50)); shuffled.append(le16(0)); shuffled.append(le16(0))
        shuffled.append(le16(n)); shuffled.append(le16(n))
        shuffled.append(le32(UInt32(directory.count))); shuffled.append(le32(UInt32(body.count)))
        shuffled.append(le16(0))
        let again = try ZipFile(data: shuffled)
        #expect(try XlsReader.read(shuffled).sheets[0]["A1"]?.value == .number(3))
        #expect(try again.rewritten(replacing: []) == shuffled)
    }

    @Test func partNamesAreTheSameWhateverTheirCase() throws {
        // Apache POI's 123233_charts.xlsx: Sheet1.xml, with its relationships in sheet1.xml.rels.
        let note = "<comments xmlns=\"\(Made.main)\"><authors><author>A</author></authors><commentList><comment ref=\"A1\" authorId=\"0\"><text><t>Hello</t></text></comment></commentList></comments>"
        let data = Made.xlsx([Made.Sheet(name: "S", xml: Made.sheetData([[("A1", "", "<v>1</v>")]]),
                                         parts: [("comments1.xml", "\(Made.rel)/comments", note)])])
        let zip = try ZipFile(data: data)
        let members = try zip.members.map { member in
            (member.name == "xl/worksheets/sheet1.xml" ? "xl/worksheets/Sheet1.xml" : member.name, try zip.read(member.name)!)
        }
        let renamed = ZipFile.make(members)
        #expect(try XlsReader.read(renamed).sheets[0].comments.first?.text == "Hello")
        #expect(reason(ZipFile.make([("a.xml", Data("<a/>".utf8)), ("A.xml", Data("<b/>".utf8))]))?.contains("two parts") == true)
    }

    @Test func aCellWhoseReferenceIsntOneFollowsTheLast() throws {
        let xml = Made.sheetData([[("A1", "t=\"inlineStr\"", "<is><t>First</t></is>"), ("B", "t=\"inlineStr\"", "<is><t>Second</t></is>"),
                                   ("XFE1", "", "<v>1</v>")]])
        let sheet = try Made.read(Made.xlsx([Made.Sheet(name: "S", xml: xml)])).sheets[0]
        #expect(sheet["B1"]?.value == .text("Second"))
        #expect(Array(sheet.cells).count == 2)
    }

    @Test func aLocalHeaderNamingAnotherPartIsDamage() {
        var data = Made.xlsx([Made.Sheet(name: "S", xml: "<sheetData/>")])
        // The first member's local header names "_Content_Types].xml"; the directory still says "[Content_Types].xml".
        #expect(data[30] == UInt8(ascii: "["))
        data[30] = UInt8(ascii: "_")
        #expect(reason(data)?.contains("damaged") == true)
    }

    @Test func twoPartsOfOneNameAreRefused() {
        let data = ZipFile.make([("a.xml", Data("<a/>".utf8)), ("a.xml", Data("<b/>".utf8))])
        #expect(reason(data)?.contains("two parts named a.xml") == true)
    }

    @Test func aZipCutShortIsDamaged() {
        let data = Made.xlsx([Made.Sheet(name: "S", xml: "<sheetData/>")])
        #expect(reason(data.prefix(data.count / 2))?.contains("damaged") == true)
    }

    @Test func encryptedIsToldFromOldXls() {
        let header: [UInt8] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]
        let name = "EncryptionInfo".utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] }
        #expect(reason(Data(header + [UInt8](repeating: 0, count: 600) + name))?.contains("password") == true)
        #expect(reason(Data(header + [UInt8](repeating: 0, count: 600)))?.contains(".xls") == true)
    }

    @Test func damagedPackageRelationshipsFallBackToTheWorkbook() throws {
        // Apache POI's xlsx-corrupted.xlsx: _rels/.rels is the word CORRUPTED. Excel repairs it; so does reading.
        let data = try ZipFile(data: Made.xlsx([Made.Sheet(name: "S", xml: Made.sheetData([[("A1", "", "<v>1</v>")]]))]))
            .rewritten(replacing: [("_rels/.rels", Data("CORRUPTED".utf8))])
        #expect(try XlsReader.read(data).sheets[0]["A1"]?.value == .number(1))
    }

    @Test func doctypeIsRefused() {
        let evil = "<!DOCTYPE x [<!ENTITY a \"aaaa\"><!ENTITY b \"&a;&a;&a;\">]><worksheet><sheetData><row r=\"1\"><c r=\"A1\" t=\"inlineStr\"><is><t>&b;</t></is></c></row></sheetData></worksheet>"
        let base = Made.xlsx([Made.Sheet(name: "S", xml: "")])
        let data = try! ZipFile(data: base).rewritten(replacing: [("xl/worksheets/sheet1.xml", Data(evil.utf8))])
        #expect(reason(data)?.contains("DTD") == true)
    }

    @Test func deepNestingDoesNotRecurse() throws {
        let deep = String(repeating: "<a>", count: 200_000) + String(repeating: "</a>", count: 200_000)
        let base = Made.xlsx([Made.Sheet(name: "S", xml: "")])
        let data = try ZipFile(data: base).rewritten(replacing: [("xl/worksheets/sheet1.xml", Data("<worksheet>\(deep)</worksheet>".utf8))])
        #expect(try XlsReader.read(data).sheets[0].rows.isEmpty)
    }

    @Test func referencesOffTheSheetAndBadIndexes() throws {
        let data = Made.xlsx([Made.Sheet(name: "S", xml: """
            <sheetData><row r="99999999"><c r="A1"><v>1</v></c></row><row r="2"><c r="XFE2"><v>1</v></c>\
            <c r="A2" t="s"><v>999</v></c><c r="B2" s="9999"><v>5</v></c><c r="C2"><v>not a number</v></c></row></sheetData>
            """)], strings: ["only"])
        let sheet = try Made.read(data).sheets[0]
        #expect(sheet.rows.map(\.index) == [1])
        #expect(sheet["A2"]?.value == .empty)
        #expect(sheet.text(at: XlsCellReference("B2")!) == "5")
        #expect(sheet["C2"]?.value == .text("not a number"))
    }

    @Test func oneHugeSharedStringInManyCellsIsRefused() throws {
        // A megabyte of text shown in 1,000 cells is a gigabyte to write out (Apache POI's poc-shared-strings.xlsx
        // has 12,000): held once, but counted for each cell against what one reading may unpack.
        let cells = (1...1000).map { [("A\($0)", "t=\"s\"", "<v>0</v>")] }
        let data = Made.xlsx([Made.Sheet(name: "S", xml: Made.sheetData(cells))], strings: [String(repeating: "x", count: 1 << 20)])
        #expect(reason(data)?.contains("far bigger") == true)
        // A string shown many times but small reads as ever.
        let small = Made.xlsx([Made.Sheet(name: "S", xml: Made.sheetData(cells))], strings: [String(repeating: "x", count: 1000)])
        #expect(try XlsReader.read(small).sheets[0].rows.count == 1000)
    }

    @Test func aUsedRangeTooBigToWriteOutThrows() throws {
        // A value in A1 and one in XFD1048576 (calamine's oversized_sparse_range.xlsx): 17 billion places.
        let data = Made.xlsx([Made.Sheet(name: "S", xml: Made.sheetData([[("A1", "", "<v>1</v>")], [("XFD1048576", "", "<v>2</v>")]]))])
        let sheet = try XlsReader.read(data).sheets[0]
        #expect(sheet.usedRange?.description == "A1:XFD1048576")
        #expect(throws: XlsError.tooLarge(places: 1_048_576 * 16_384, limit: XlsSheet.defaultPlaceLimit)) { try sheet.csv() }
        #expect(try sheet.grid(XlsRange("A1:B2")!) == [["1", ""], ["", ""]])
        #expect(try sheet.grid(XlsRange("XFC1048576:XFD1048576")!) == [["", "2"]])
    }

    @Test func damagedAtRandomNeverCrashes() throws {
        var generator = SystemRandomNumberGenerator()
        let base = Made.xlsx([Made.Sheet(name: "S", xml: Made.sheetData([
            [("A1", "t=\"s\"", "<v>0</v>"), ("B1", "s=\"1\"", "<f t=\"shared\" ref=\"B1:B2\" si=\"0\">A1*2</f><v>1</v>")],
            [("B2", "", "<f t=\"shared\" si=\"0\"/><v>2</v>")]]))], strings: ["<r><rPr><b/></rPr><t>x</t></r>"],
            styles: Made.styles(formats: ["# ??/??;[Red]0.0E+0;\"z\";@", "[h]:mm:ss.000 AM/PM"]))
        // The parts themselves damaged, so that the XML and not only the zip is tested.
        let zip = try ZipFile(data: base)
        let parts = zip.members.map(\.name)
        for _ in 0..<400 {
            var replacing: [(name: String, data: Data)] = []
            for name in parts {
                var bytes = [UInt8](try zip.read(name)!)
                for _ in 0..<Int.random(in: 0...6, using: &generator) where !bytes.isEmpty {
                    let at = Int.random(in: 0..<bytes.count, using: &generator)
                    switch Int.random(in: 0...2, using: &generator) {
                    case 0: bytes[at] = UInt8.random(in: 0...255, using: &generator)
                    case 1: bytes.remove(at: at)
                    default: bytes.insert(Array("<>&\"'/;#?0.".utf8).randomElement(using: &generator)!, at: at)
                    }
                }
                replacing.append((name, Data(bytes)))
            }
            let damaged = try zip.rewritten(replacing: replacing)
            if let book = try? XlsReader.read(damaged) {
                for sheet in book.sheets { _ = try sheet.csv() }
            }
            // The zip damaged too.
            var raw = [UInt8](damaged)
            raw[Int.random(in: 0..<raw.count, using: &generator)] ^= 0xFF
            _ = try? XlsReader.read(Data(raw))
        }
        // Format codes at random, on numbers at random.
        let alphabet = Array("0#?.,%E+-/@;[]\"\\_*ymdhsAMP: General$<>=Red")
        for _ in 0..<3000 {
            let code = String((0..<Int.random(in: 0...24, using: &generator)).map { _ in alphabet.randomElement(using: &generator)! })
            let value = [0, -1, 1e300, -1e-300, 0.5, 123456.789, 2958466, Double.random(in: -1e6...1e6, using: &generator)].randomElement(using: &generator)!
            _ = XlsNumberFormat.format(.number(value), code: code)
            _ = XlsNumberFormat.format(.text("t"), code: code)
        }
    }
}

@Suite struct RealFileTests {
    /// `Openpyxl.xlsx` was written by openpyxl 3.1 (Python): a summary sheet with styles, a formula, a merge, a note,
    /// a link and frozen panes, and a hidden sheet.
    @Test func openpyxlWorkbook() throws {
        let book = try XlsReader.read(Made.fixture("Openpyxl.xlsx"))
        #expect(book.sheets.map(\.name) == ["Summary", "Notes"])
        #expect(book.sheets[1].state == .hidden)
        let sheet = book.sheets[0]
        #expect(try sheet.csv() == "Claim,Amount (£)\r\nDelay,\"£125,000.50\"\r\nDate,1 May 2024 14:30\r\nShare,37.5%\r\nTotal,\r\nMerged,\r\nLink,\r\n")
        #expect(sheet["B5"]?.formula?.text == "B2*B4")
        #expect(sheet.date(of: sheet["B3"]!) == ISO8601DateFormatter().date(from: "2024-05-01T14:30:00Z"))
        #expect(sheet.mergedCells == [XlsRange("A6:B6")!])
        #expect(sheet.frozenRows == 1 && sheet.frozenColumns == 0)
        #expect(sheet.hyperlink(at: XlsCellReference("A7")!)?.target == "https://example.com/")
        #expect(sheet.comment(at: XlsCellReference("B2")!)?.text == "Checked against invoice")
        #expect(sheet.comment(at: XlsCellReference("B2")!)?.author == "Reviewer")
        let font = try #require(book.styles.font(forStyle: sheet["A1"]!.style))
        #expect(font.bold && book.rgb(font.color!) == 0xFF0000)
        #expect(sheet.columns.first?.width == 18)
        #expect(try book.zip.rewritten(replacing: []) == Data(contentsOf: Made.fixture("Openpyxl.xlsx")))
    }
}

extension RealFileTests {
    /// `Excel.xlsx` was written by Excel for the Mac (16, 2025), driven by AppleScript: values, formulas filled down
    /// (so stored as one shared formula), number formats custom and built-in, a merge, a note, a link, a table, a
    /// defined name, and a sheet of awkward text. Each expected string is what Excel shows in the cell. The author's name
    /// and folder were taken out afterwards (the note's author is "Reviewer").
    @Test func excelWorkbook() throws {
        let url = Made.fixture("Excel.xlsx")
        let book = try XlsReader.read(url)
        #expect(book.sheets.map(\.name) == ["Costs", "Workings", "Text & Dates"])
        #expect(book.activeSheet == 0)
        #expect(!book.date1904)
        #expect(book.definedNames == [XlsDefinedName(name: "Total", formula: "Costs!$B$7", sheet: nil, hidden: false)])
        #expect(book.themeColors.count == 12)

        let costs = book.sheets[0]
        #expect(try costs.grid() == [
            ["Claim file", "Amount", "Share", "Weighted"],
            ["Delay", "125,000.50", "40.0%", "£50,000"],
            ["Disruption", "48,250.25", "25.0%", "£12,063"],
            ["Prolongation", "2.68", "15.0%", "£0"],              // 2.675 is stored as 2.6749999999999998
            ["Interest", "1,234,567.00", "12.5%", "£154,321"],
            ["Fees", "(1,500.00)", "7.5%", "-£113"],
            ["Total", "1,406,320.43", "", ""],
            ["", "", "", ""],
            ["Date", "Wednesday 1 May 2024 2:30 PM", "", ""],
            ["Elapsed", "36:00:00", "", ""],                      // built-in 46
            ["Fraction", "3 1/4", "", ""],                        // built-in 12
            ["#DIV/0!", "TRUE", "", ""],
            ["", "", "", ""],
            ["Merged heading", "", "", ""],
        ])
        // D3 holds the shared formula for D3:D6; D2 was kept apart by Excel. Each reads as Excel shows it.
        #expect(costs["D2"]?.formula == XlsFormula(text: "B2*C2", kind: .normal))
        #expect(costs["D3"]?.formula == XlsFormula(text: "B3*C3", kind: .shared))
        #expect(costs["D6"]?.formula == XlsFormula(text: "B6*C6", kind: .shared))
        #expect(costs["B7"]?.formula?.text == "SUM(B2:B6)")
        #expect(costs["A12"]?.formula?.text == "1/0")
        #expect(costs["B12"]?.formula?.text == "B7>0")
        #expect(costs.date(of: costs["B9"]!) == ISO8601DateFormatter().date(from: "2024-05-01T14:30:00Z"))
        #expect(costs.mergedCells == [XlsRange("A14:D14")!])
        #expect(costs.dimension == XlsRange("A1:D14"))
        #expect(costs.columns.map(\.columns) == [0...0, 1...1, 3...3])
        #expect(costs.hyperlink(at: XlsCellReference("A1")!)?.target == "https://example.com/claim?id=1&x=2")
        let note = try #require(costs.comment(at: XlsCellReference("B2")!))
        #expect(!note.threaded && note.text == "Checked against invoice" && note.author == "Reviewer")
        #expect(costs.tables.count == 1)
        #expect(costs.tables.first?.name == "Table1")
        #expect(costs.tables.first?.range == XlsRange("A1:D6"))
        #expect(costs.tables.first?.columnNames == ["Claim file", "Amount", "Share", "Weighted"])
        let header = try #require(book.styles.font(forStyle: costs["B1"]!.style))
        #expect(header.bold && header.name == "Aptos Narrow" && header.size == 12)
        #expect(book.rgb(book.styles.fill(forStyle: costs["B1"]!.style)!.foreground!) == 0xFFFF00)
        #expect(book.rgb(book.styles.font(forStyle: costs["A1"]!.style)!.color!) == book.themeColors[10])   // hyperlink colour

        let workings = book.sheets[1]
        #expect(try workings.grid() == [["hidden working"], ["703160.2125"]])
        #expect(workings["A2"]?.formula?.text == "Costs!B7/2")

        let text = book.sheets[2]
        #expect(try text.grid() == [["Café – ünïcödé"], ["  leading and trailing  "], ["Line one\nLine two"], ["00123"], ["3/15/2023"]])
        #expect(try text.csv() == "Café – ünïcödé\r\n  leading and trailing  \r\n\"Line one\nLine two\"\r\n00123\r\n3/15/2023\r\n")

        // Read on demand, the same; written again with nothing replaced, the same bytes.
        let lazy = try XlsReader.read(url, sheets: .onDemand)
        #expect(try lazy.sheets[0].loaded().grid() == costs.grid())
        #expect(try book.zip.rewritten(replacing: []) == Data(contentsOf: url))
    }
}

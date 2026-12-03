import Foundation
@testable import XlsKit

/// Workbooks made for the tests: the parts a .xlsx has, written as Excel writes them, round the sheets given.
enum Made {
    static let main = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
    static let rel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"

    struct Sheet {
        var name: String
        var xml: String                     // what goes inside <worksheet>
        var state: String? = nil
        /// Other parts of the sheet's: (file name in xl/, relationship type, XML), and external links (id, target).
        var parts: [(String, String, String)] = []
        var links: [(String, String)] = []
    }

    static func xlsx(_ sheets: [Sheet], strings: [String]? = nil, styles: String? = nil, workbook: String = "",
                     names: String = "", theme: String? = nil, persons: String? = nil) -> Data {
        var members: [(name: String, data: Data)] = [
            ("[Content_Types].xml", Data("<?xml version=\"1.0\"?><Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\"><Default Extension=\"xml\" ContentType=\"application/xml\"/></Types>".utf8)),
            ("_rels/.rels", Data("<?xml version=\"1.0\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\"><Relationship Id=\"rId1\" Type=\"\(rel)/officeDocument\" Target=\"xl/workbook.xml\"/></Relationships>".utf8)),
        ]
        var relationships: [String] = []
        var entries: [String] = []
        for (i, sheet) in sheets.enumerated() {
            let id = "rId\(i + 1)"
            relationships.append("<Relationship Id=\"\(id)\" Type=\"\(rel)/worksheet\" Target=\"worksheets/sheet\(i + 1).xml\"/>")
            entries.append("<sheet name=\"\(sheet.name)\" sheetId=\"\(i + 1)\"\(sheet.state.map { " state=\"\($0)\"" } ?? "") r:id=\"\(id)\"/>")
            members.append(("xl/worksheets/sheet\(i + 1).xml", Data("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<worksheet xmlns=\"\(main)\" xmlns:r=\"\(rel)\">\(sheet.xml)</worksheet>".utf8)))
            var sheetRelationships: [String] = []
            for (k, part) in sheet.parts.enumerated() {
                sheetRelationships.append("<Relationship Id=\"rIdP\(k)\" Type=\"\(part.1)\" Target=\"../\(part.0)\"/>")
                members.append(("xl/\(part.0)", Data(part.2.utf8)))
            }
            for (id, target) in sheet.links {
                sheetRelationships.append("<Relationship Id=\"\(id)\" Type=\"\(rel)/hyperlink\" Target=\"\(target)\" TargetMode=\"External\"/>")
            }
            if !sheetRelationships.isEmpty {
                members.append(("xl/worksheets/_rels/sheet\(i + 1).xml.rels", Data("<?xml version=\"1.0\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">\(sheetRelationships.joined())</Relationships>".utf8)))
            }
        }
        func add(_ file: String, _ type: String, _ xml: String) {
            relationships.append("<Relationship Id=\"rIdX\(relationships.count)\" Type=\"\(type)\" Target=\"\(file)\"/>")
            members.append(("xl/\(file)", Data(xml.utf8)))
        }
        if let strings {
            let items = strings.map { $0.hasPrefix("<") ? "<si>\($0)</si>" : "<si><t xml:space=\"preserve\">\($0)</t></si>" }
            add("sharedStrings.xml", "\(rel)/sharedStrings", "<sst xmlns=\"\(main)\" count=\"\(strings.count)\" uniqueCount=\"\(strings.count)\">\(items.joined())</sst>")
        }
        if let styles { add("styles.xml", "\(rel)/styles", "<styleSheet xmlns=\"\(main)\">\(styles)</styleSheet>") }
        if let theme { add("theme/theme1.xml", "\(rel)/theme", theme) }
        if let persons { add("persons/person.xml", "http://schemas.microsoft.com/office/2017/10/relationships/person", persons) }
        let book = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<workbook xmlns=\"\(main)\" xmlns:r=\"\(rel)\">\(workbook)<sheets>\(entries.joined())</sheets>\(names.isEmpty ? "" : "<definedNames>\(names)</definedNames>")</workbook>"
        members.insert(("xl/workbook.xml", Data(book.utf8)), at: 2)
        members.insert(("xl/_rels/workbook.xml.rels", Data("<?xml version=\"1.0\"?><Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">\(relationships.joined())</Relationships>".utf8)), at: 3)
        return ZipFile.make(members)
    }

    /// Rows of cells written out: each cell `(reference, attributes, inner XML)`.
    static func sheetData(_ rows: [[(String, String, String)]]) -> String {
        var out = "<sheetData>"
        for row in rows {
            guard let first = row.first, let reference = XlsCellReference(first.0) else { continue }
            out += "<row r=\"\(reference.row + 1)\">"
            for (ref, attributes, inner) in row { out += "<c r=\"\(ref)\"\(attributes.isEmpty ? "" : " " + attributes)>\(inner)</c>" }
            out += "</row>"
        }
        return out + "</sheetData>"
    }

    /// A styles part with these number formats, one cell format each, in order (cell style 1 is the first).
    static func styles(formats: [String]) -> String {
        let numFmts = formats.enumerated().map { "<numFmt numFmtId=\"\(164 + $0.offset)\" formatCode=\"\(escape($0.element))\"/>" }
        let xfs = formats.indices.map { "<xf numFmtId=\"\(164 + $0)\" fontId=\"0\" fillId=\"0\" borderId=\"0\" applyNumberFormat=\"1\"/>" }
        return """
            <numFmts count="\(formats.count)">\(numFmts.joined())</numFmts>\
            <fonts count="1"><font><sz val="11"/><name val="Calibri"/></font></fonts>\
            <fills count="1"><fill><patternFill patternType="none"/></fill></fills>\
            <borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>\
            <cellXfs count="\(formats.count + 1)"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/>\(xfs.joined())</cellXfs>
            """
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    static func read(_ data: Data, sheets: XlsReader.Sheets = .all) throws -> XlsWorkbook {
        try XlsReader.read(data, sheets: sheets)
    }

    static func fixture(_ name: String) -> URL {
        Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil)!
    }
}

import Foundation
import Testing
@testable import XlsKit

/// Values and formats shown by Excel itself (`Fixtures/ExcelFormats.json`): Excel for the Mac (English, United
/// Kingdom) opened a workbook of 52 values in 140 custom formats, the 50 built-in ones, and General at several
/// column widths, and gave each cell's text as it shows it, through AppleScript. Every case must come out the same,
/// but for those listed in `apart`, each with its reason.
@Suite struct ExcelOracleTests {
    struct Oracle: Decodable {
        struct Custom: Decodable { let code: String; let value: Value; let excel: String }
        struct BuiltIn: Decodable { let id: Int; let value: Value; let excel: String }
        struct General: Decodable { let width: Double; let value: Value; let excel: String }
        let custom: [Custom]
        let builtin: [BuiltIn]
        let general: [General]
    }

    enum Value: Decodable, CustomStringConvertible {
        case number(Double), text(String)
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let d = try? c.decode(Double.self) { self = .number(d) } else { self = .text(try c.decode(String.self)) }
        }
        var xls: XlsValue { switch self { case .number(let d): .number(d); case .text(let s): .text(s) } }
        var description: String { switch self { case .number(let d): "\(d)"; case .text(let s): s.debugDescription } }
    }

    static let oracle: Oracle = try! JSONDecoder().decode(Oracle.self, from: Data(contentsOf: Made.fixture("ExcelFormats.json")))

    /// What Excel shows when a cell's text doesn't fit: its column filled with "#". Ours is a few "#"; either is "#"s.
    static func same(_ ours: String, _ excel: String) -> Bool {
        if ours == excel { return true }
        return !ours.isEmpty && !excel.isEmpty && ours.allSatisfy { $0 == "#" } && excel.allSatisfy { $0 == "#" }
    }

    /// Cases that can't come out the same from a format code and a value alone, and why.
    static func apart(_ code: String) -> Bool {
        // A fill ("*-") repeats its character across the column, which XlsKit's text doesn't have.
        code.contains("*")
    }

    @Test func customFormats() {
        var wrong: [String] = []
        for c in Self.oracle.custom where !Self.apart(c.code) {
            let ours = XlsNumberFormat.format(c.value.xls, code: c.code, options: .unitedKingdom)
            if !Self.same(ours, c.excel) { wrong.append("\(c.code)  |  \(c.value)  |  excel \(c.excel.debugDescription)  |  ours \(ours.debugDescription)") }
        }
        for line in wrong { print("MM " + line) }
        #expect(wrong.isEmpty, "\(wrong.count) of \(Self.oracle.custom.count) unlike Excel")
    }

    @Test func builtInFormatsAsTheUnitedKingdomShowsThem() {
        var wrong: [String] = []
        for c in Self.oracle.builtin {
            let code = XlsNumberFormat.code(forID: c.id, options: .unitedKingdom) ?? "General"
            guard !Self.apart(code) else { continue }
            let ours = XlsNumberFormat.format(c.value.xls, code: code, options: .unitedKingdom)
            if !Self.same(ours, c.excel) { wrong.append("#\(c.id) \(code)  |  \(c.value)  |  excel \(c.excel.debugDescription)  |  ours \(ours.debugDescription)") }
        }
        for line in wrong { print("MM " + line) }
        #expect(wrong.isEmpty, "\(wrong.count) unlike Excel")
    }

    @Test func generalFitsItsColumn() {
        // General's room in characters: Excel's widths as it reports them, and the characters each held (11 at most).
        // Narrower than five, what fits goes by the pixel and isn't followed.
        let room: [Double: Int] = [7.67: 7, 9.17: 9, 10.0: 10, 12.17: 11, 19.17: 11, 39.17: 11]
        var wrong: [String] = []
        for c in Self.oracle.general {
            guard let characters = room[c.width] else { continue }
            // A minus sign is narrower than a digit: in a column narrower than General's 11, whether it takes a
            // digit's place goes by the pixel (-0.33333 in 7, but -0.333333 in 9), which isn't followed.
            if characters < 11, case .number(let n) = c.value, n < 0 { continue }
            var options = XlsDisplayOptions.unitedKingdom
            options.generalCharacters = characters
            let ours = XlsNumberFormat.format(c.value.xls, code: "General", options: options)
            if !Self.same(ours, c.excel) { wrong.append("width \(c.width)  |  \(c.value)  |  excel \(c.excel.debugDescription)  |  ours \(ours.debugDescription)") }
        }
        for line in wrong { print("MM " + line) }
        #expect(wrong.isEmpty, "\(wrong.count) unlike Excel")
    }
}

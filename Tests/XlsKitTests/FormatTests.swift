import Foundation
import Testing
@testable import XlsKit

@Suite struct FormatTests {
    func f(_ value: Double, _ code: String, date1904: Bool = false) -> String {
        XlsNumberFormat.format(.number(value), code: code, date1904: date1904)
    }

    @Test func general() {
        let cases: [(Double, String)] = [
            (0, "0"), (1, "1"), (-1.5, "-1.5"), (0.1 + 0.2, "0.3"), (1234567.891234, "1234567.891"),
            (123456789012, "1.23457E+11"), (0.0001, "0.0001"), (0.00001, "0.00001"), (0.0000001, "0.0000001"), (1e-10, "1E-10"), (12345678901, "12345678901"),
            (1.0 / 3, "0.333333333"), (2.0 / 3, "0.666666667"), (-0.000000123, "-0.000000123"), (0.000000000123456, "1.23456E-10"), (1e100, "1E+100"),
            (100, "100"), (99999999999.5, "1E+11"),
        ]
        for (value, expected) in cases { #expect(f(value, "General") == expected, "\(value)") }
    }

    @Test func numbers() {
        let cases: [(Double, String, String)] = [
            (1234.567, "0", "1235"), (1234.567, "0.00", "1234.57"), (1234.567, "#,##0", "1,235"),
            (1234.567, "#,##0.00", "1,234.57"), (1234567, "#,##0", "1,234,567"), (1234567890, "0,000", "1,234,567,890"),
            (2.675, "0.00", "2.68"), (1.005, "0.00", "1.01"), (-5, "0", "-5"), (5, "0\" items\"", "5 items"),
            (0.5, "#.00", ".50"), (12.5, ".00", "12.50"), (123, "00000", "00123"), (0, "#,##0", "0"), (0, "#,###", ""),
            (1.5, "0.0#", "1.5"), (1.567, "0.0#", "1.57"), (1.5, "0.???", "1.5  "), (7, "0.", "7."),
            (0.5, "0%", "50%"), (0.1234, "0.00%", "12.34%"), (1234567, "#,##0,", "1,235"), (1234567, "0.0,,", "1.2"),
            (12345, "0.00E+00", "1.23E+04"), (0.00012, "0.00E+00", "1.20E-04"), (12345, "##0.0E+0", "12.3E+3"),
            (0.00012, "##0.0E+0", "120.0E-6"), (0, "0.00E+00", "0.00E+00"), (123456, "0E+0", "1E+5"),
            (-1234.5, "#,##0.00;(#,##0.00)", "(1,234.50)"), (1234.5, "#,##0.00;(#,##0.00)", "1,234.50"),
            (0, "0;-0;\"zero\"", "zero"), (-3, "0;-0;\"zero\"", "-3"), (-1.5, "0.00;[Red]-0.00", "-1.50"),
            (1234.567, "[$€-407] #,##0.00", "€ 1,234.57"), (1234.567, "\"£\"#,##0.00", "£1,234.57"),
            (1234.5, "_(* #,##0.00_);_(* \\(#,##0.00\\);_(* \"-\"??_);_(@_)", " 1,234.50 "),
            (-1234.5, "_(* #,##0.00_);_(* \\(#,##0.00\\);_(* \"-\"??_);_(@_)", " (1,234.50)"),
            (500, "[<1000]0;0.0,\"K\"", "500"), (12345, "[<1000]0;0.0,\"K\"", "12.3K"),
            (5551234, "000-0000", "555-1234"), (42, "General\" units\"", "42 units"), (42, "@", "42"),
            (-0.001, "0.00", "0.00"), (-0.001, "0.00;(0.00)", "(0.00)"), (1e20, "0", "100000000000000000000"),
        ]
        for (value, code, expected) in cases { #expect(f(value, code) == expected, "\(value) as \(code)") }
    }

    @Test func fractions() {
        let cases: [(Double, String, String)] = [
            (0.5, "# ?/?", " 1/2"), (1.25, "# ?/?", "1 1/4"), (0.333, "?/?", "1/3"), (1.5, "?/?", "3/2"),
            (0.3, "# ?/8", " 2/8"), (3.14159, "# ??/??", "3  1/7 "), (3.14159, "??/??", "22/7 "), (5, "# ?/?", "5    "), (0, "# ?/?", "0    "),
        ]
        for (value, code, expected) in cases { #expect(f(value, code) == expected, "\(value) as \(code)") }
    }

    @Test func dates() {
        let cases: [(Double, String, String)] = [
            (45000, "yyyy-mm-dd", "2023-03-15"), (45000, "m/d/yy", "3/15/23"), (45000, "d-mmm-yy", "15-Mar-23"),
            (45000, "dddd, mmmm d, yyyy", "Wednesday, March 15, 2023"), (45000, "ddd d mmmmm", "Wed 15 M"),
            (45000.75, "d mmm yyyy h:mm AM/PM", "15 Mar 2023 6:00 PM"), (45000.75, "h:mm a/p", "6:00 p"),
            (45000.5104166667, "h:mm", "12:15"), (45000.5104166667, "mm:ss", "15:00"), (0, "hh:mm AM/PM", "12:00 AM"),
            (1, "yyyy-mm-dd", "1900-01-01"), (59, "yyyy-mm-dd", "1900-02-28"), (60, "yyyy-mm-dd", "1900-02-29"),
            (61, "yyyy-mm-dd", "1900-03-01"), (0, "yyyy-mm-dd", "1900-01-00"), (1, "dddd", "Sunday"), (61, "dddd", "Thursday"),
            (1.5, "[h]:mm:ss", "36:00:00"), (0.0000116, "mm:ss.0", "00:01.0"), (0.99999999, "h:mm:ss", "0:00:00"),
            (0.0625, "[mm]", "90"), (2958465, "yyyy-mm-dd", "9999-12-31"), (-1, "yyyy-mm-dd", "###########"),
            (45000, "[$-F800]", "Wednesday, March 15, 2023"), (45000, "yyyy\"年\"m\"月\"d\"日\"", "2023年3月15日"),
        ]
        for (value, code, expected) in cases { #expect(f(value, code) == expected, "\(value) as \(code)") }
        #expect(f(0, "yyyy-mm-dd", date1904: true) == "1904-01-01")
        #expect(f(0, "dddd", date1904: true) == "Friday")
        #expect(XlsNumberFormat.isDate("dd/mm/yyyy"))
        #expect(XlsNumberFormat.isDate("[h]:mm"))
        #expect(!XlsNumberFormat.isDate("0.00"))
        #expect(!XlsNumberFormat.isDate("\"day\" 0"))
    }

    @Test func serials() {
        let date = XlsNumberFormat.date(fromSerial: 45000.5)!
        #expect(date == ISO8601DateFormatter().date(from: "2023-03-15T12:00:00Z"))
        #expect(XlsNumberFormat.serial(from: date) == 45000.5)
        #expect(XlsNumberFormat.date(fromSerial: 1) == ISO8601DateFormatter().date(from: "1900-01-01T00:00:00Z"))
        #expect(XlsNumberFormat.date(fromSerial: 60) == nil)
        #expect(XlsNumberFormat.date(fromSerial: 0, date1904: true) == ISO8601DateFormatter().date(from: "1904-01-01T00:00:00Z"))
    }

    @Test func textAndOthers() {
        #expect(XlsNumberFormat.format(.text("abc"), code: "@") == "abc")
        #expect(XlsNumberFormat.format(.text("x"), code: "0;0;0;\"<\"@\">\"") == "<x>")
        #expect(XlsNumberFormat.format(.text("x"), code: "0.00") == "x")
        #expect(XlsNumberFormat.format(.bool(true), code: "General") == "TRUE")
        #expect(XlsNumberFormat.format(.error("#DIV/0!"), code: "0.00") == "#DIV/0!")
        #expect(XlsNumberFormat.format(.number(5), code: ";;;") == "")
    }
}

@Suite struct FormulaShiftTests {
    @Test func shifting() {
        let cases: [(String, Int, Int, String)] = [
            ("A1+$B$2+B$3+$C4", 1, 1, "B2+$B$2+C$3+$C5"), ("SUM(A1:A10)", 2, 0, "SUM(A3:A12)"),
            ("Sheet1!A1&\"A1\"", 1, 0, "Sheet1!A2&\"A1\""), ("'My Sheet'!B2*LOG10(C3)", 1, 0, "'My Sheet'!B3*LOG10(C4)"),
            ("SUM(A:A)", 0, 1, "SUM(B:B)"), ("SUM($A:B)", 0, 1, "SUM($A:C)"), ("SUM(1:1)", 2, 0, "SUM(3:3)"),
            ("Table1[Amount]*A1", 1, 0, "Table1[Amount]*A2"), ("Table1[[#This Row],[A1]]+A1", 1, 0, "Table1[[#This Row],[A1]]+A2"),
            ("A1", -1, 0, "#REF!"), ("IF(A1>1.5,\"it's\",#N/A)", 3, 0, "IF(A4>1.5,\"it's\",#N/A)"),
            ("'It''s'!A1", 0, 2, "'It''s'!C1"), ("XFD1", 0, 1, "#REF!"),
        ]
        for (formula, rows, columns, expected) in cases {
            #expect(FormulaShift.shift(formula, rows: rows, columns: columns) == expected, "\(formula)")
        }
    }
}

@Suite struct ReferenceTests {
    @Test func references() {
        #expect(XlsCellReference("A1") == XlsCellReference(row: 0, column: 0))
        #expect(XlsCellReference("$AB$12") == XlsCellReference(row: 11, column: 27))
        #expect(XlsCellReference("xfd1048576") == XlsCellReference(row: 1_048_575, column: 16383))
        for bad in ["", "A", "1", "A0", "XFE1", "A1048577", "AAAA1", "A1B", "A 1"] { #expect(XlsCellReference(bad) == nil, "\(bad)") }
        #expect(XlsCellReference.columnName(0) == "A")
        #expect(XlsCellReference.columnName(25) == "Z")
        #expect(XlsCellReference.columnName(26) == "AA")
        #expect(XlsCellReference.columnName(16383) == "XFD")
        #expect(XlsRange("C4:A1")?.description == "A1:C4")
        #expect(XlsRange("B:C")?.columns == 1...2)
        #expect(XlsRange("3:5")?.rows == 2...4)
    }
}

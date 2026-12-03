import Foundation

/// Excel's number formats: a value written as a cell with that format shows it (`#,##0.00`, `d mmm yyyy`,
/// `0.0%;[Red]-0.0%`, `# ?/?`), in English and with "." and "," as Excel in the United States writes them.
public enum XlsNumberFormat {
    /// The formats every workbook has without defining them, by id, as Excel in English (United States) shows
    /// them. Some follow the computer's settings in Excel (14, the short date, among them): see `XlsDisplayOptions`.
    public static let builtIn: [Int: String] = [
        0: "General", 1: "0", 2: "0.00", 3: "#,##0", 4: "#,##0.00",
        5: "$#,##0_);($#,##0)", 6: "$#,##0_);[Red]($#,##0)", 7: "$#,##0.00_);($#,##0.00)",
        8: "$#,##0.00_);[Red]($#,##0.00)", 9: "0%", 10: "0.00%", 11: "0.00E+00", 12: "# ?/?", 13: "# ??/??",
        14: "m/d/yyyy", 15: "d-mmm-yy", 16: "d-mmm", 17: "mmm-yy", 18: "h:mm AM/PM", 19: "h:mm:ss AM/PM",
        20: "h:mm", 21: "h:mm:ss", 22: "m/d/yyyy h:mm",
        37: "#,##0 ;(#,##0)", 38: "#,##0 ;[Red](#,##0)", 39: "#,##0.00 ;(#,##0.00)", 40: "#,##0.00 ;[Red](#,##0.00)",
        41: #"_(* #,##0_);_(* \(#,##0\);_(* "-"_);_(@_)"#,
        42: #"_("$"* #,##0_);_("$"* \(#,##0\);_("$"* "-"_);_(@_)"#,
        43: #"_(* #,##0.00_);_(* \(#,##0.00\);_(* "-"??_);_(@_)"#,
        44: #"_("$"* #,##0.00_);_("$"* \(#,##0.00\);_("$"* "-"??_);_(@_)"#,
        45: "mm:ss", 46: "[h]:mm:ss", 47: "mm:ss.0", 48: "##0.0E+0", 49: "@",
        // Ids the standard keeps for East Asian formats, which Excel elsewhere shows as its short date or a time.
        27: "m/d/yyyy", 28: "m/d/yyyy", 29: "m/d/yyyy", 30: "m/d/yyyy", 31: "m/d/yyyy", 32: "h:mm:ss", 33: "h:mm:ss",
        34: "h:mm:ss", 35: "h:mm:ss", 36: "m/d/yyyy",   // 47 is "mmss.0" in the standard, a slip
    ]

    /// The code a built-in format has where the computer's settings are these: Excel shows the short date (14),
    /// the currency formats and some times as the computer is set up.
    public static func code(forID id: Int, options: XlsDisplayOptions = .unitedStates) -> String? {
        options.builtInFormats[id] ?? builtIn[id]
    }

    /// Whether a format shows numbers as dates or times.
    public static func isDate(_ code: String) -> Bool {
        Parsed.of(code).sections.first?.isDate ?? false
    }

    /// The value as a cell with this format shows it.
    public static func format(_ value: XlsValue, code: String, date1904: Bool = false,
                              options: XlsDisplayOptions = .unitedStates) -> String {
        switch value {
        case .empty: return ""
        case .bool(let flag): return flag ? "TRUE" : "FALSE"
        case .error(let error): return error
        case .text(let text): return Parsed.of(resolve(code, options)).text(text)
        case .number(let number):
            return Parsed.of(resolve(code, options)).number(number, date1904: date1904, room: options.generalCharacters)
        }
    }

    /// A code that stands for the computer's own long date (`[$-F800]`) or time (`[$-F400]`), as `options` has them.
    static func resolve(_ code: String, _ options: XlsDisplayOptions) -> String {
        guard code.contains("[$-") else { return code }
        let upper = code.uppercased()
        if upper.contains("[$-F800]") { return options.systemLongDate }
        if upper.contains("[$-F400]") { return options.systemTime }
        return code
    }

    /// A day count as a date: days since 1899-12-30 (1900 system, from 1900-03-01 on; Excel takes 1900 to be a leap
    /// year, so its serials before then are a day out and 60 is a 29 February that never was) or since 1904-01-01.
    /// In UTC: Excel's dates are dates on a calendar, not instants. Nil for serial 60 and before 1900-01-01.
    public static func date(fromSerial serial: Double, date1904: Bool = false) -> Date? {
        guard serial.isFinite, serial >= 0, serial < 2_958_466 else { return nil }
        var days = serial.rounded(.down)
        if !date1904 {
            if days == 60 || days == 0 { return nil }
            if days < 60 { days += 1 }
        }
        let epochDay = date1904 ? -24107.0 : -25569.0   // 1904-01-01 and 1899-12-30, as days from 1970
        let seconds = ((days + epochDay) * 86400 + ((serial - serial.rounded(.down)) * 86400 * 1000).rounded() / 1000)
        return Date(timeIntervalSince1970: seconds)
    }

    /// A date as Excel's day count (see `date(fromSerial:)`), in UTC.
    public static func serial(from date: Date, date1904: Bool = false) -> Double {
        var serial = date.timeIntervalSince1970 / 86400 + (date1904 ? 24107 : 25569)
        if !date1904, serial < 61 { serial -= 1 }
        return serial
    }
}

/// How cells are shown where Excel goes by the computer's settings, or by the width of the column.
public struct XlsDisplayOptions: Sendable {
    /// Built-in formats as these settings show them, by id, where they differ from the United States' (`builtIn`).
    public var builtInFormats: [Int: String]
    /// What `[$-F800]` stands for: the computer's long date.
    public var systemLongDate: String
    /// What `[$-F400]` stands for: the computer's time.
    public var systemTime: String
    /// The most characters General shows a number in, the minus sign apart. Excel fits General to its column: 11 is
    /// the most it ever shows (and what a column of Excel for Windows' standard width holds); a column of Excel for
    /// the Mac's standard width holds 10, a narrower one fewer.
    public var generalCharacters: Int

    public init(builtInFormats: [Int: String] = [:], systemLongDate: String = "dddd, mmmm d, yyyy",
                systemTime: String = "h:mm:ss AM/PM", generalCharacters: Int = 11) {
        self.builtInFormats = builtInFormats
        self.systemLongDate = systemLongDate
        self.systemTime = systemTime
        self.generalCharacters = max(1, min(generalCharacters, 11))
    }

    /// Excel in English (United States): the built-in formats as the standard gives them.
    public static let unitedStates = XlsDisplayOptions()

    /// Excel in English (United Kingdom), as Excel for the Mac set up for the United Kingdom shows them.
    public static let unitedKingdom = XlsDisplayOptions(builtInFormats: [
        5: "£#,##0_);(£#,##0)", 6: "£#,##0_);[Red](£#,##0)", 7: "£#,##0.00_);(£#,##0.00)",
        8: "£#,##0.00_);[Red](£#,##0.00)",
        14: "dd/mm/yyyy", 15: "dd-mmm-yy", 16: "dd-mmm", 17: "mmm-yy", 18: "h:mm am/pm", 19: "h:mm:ss am/pm",
        20: "hh:mm", 21: "hh:mm:ss", 22: "dd/mm/yyyy hh:mm",
        27: "dd/mm/yyyy", 28: "dd/mm/yyyy", 29: "dd/mm/yyyy", 30: "dd/mm/yyyy", 31: "dd/mm/yyyy",
        32: "hh:mm:ss", 33: "hh:mm:ss", 34: "hh:mm:ss", 35: "hh:mm:ss", 36: "dd/mm/yyyy",
        41: #"_-* #,##0_-;\-* #,##0_-;_-* "-"_-;_-@_-"#,
        42: #"_-"£"* #,##0_-;\-"£"* #,##0_-;_-"£"* "-"_-;_-@_-"#,
        43: #"_-* #,##0.00_-;\-* #,##0.00_-;_-* "-"??_-;_-@_-"#,
        44: #"_-"£"* #,##0.00_-;\-"£"* #,##0.00_-;_-"£"* "-"??_-;_-@_-"#,
    ], systemLongDate: "dddd, d mmmm yyyy", systemTime: "hh:mm:ss")
}

// MARK: Parsing

/// A format code read into its sections, once: formatting a column of a million cells parses its code once.
struct Parsed: Sendable {
    let sections: [Section]
    /// The sections numbers are shown with, and the one for text: the fourth, or a last one with "@" in it.
    let numeric: [Section]
    let textSection: Section?

    struct Section: Sendable {
        var tokens: [Token] = []
        /// The colour it shows in (`[Red]`, `[Color10]`), as RGB.
        var color: UInt32?
        /// The character a fill (`* `, `*-`) repeats across the cell; where it goes is `Parsed.fillMark` in the text.
        var fill: Character?
        var condition: (op: String, value: Double)?
        var isDate = false
        var hasText = false
        var hasDigits = false
        var isGeneral = false
    }

    enum Token: Sendable, Equatable {
        case literal(String)
        case digit(Character)          // 0 # ?
        case point
        case comma
        case percent
        case exponent(plus: Bool)      // E+ or E-
        case slash
        case text                      // @
        case general
        case year(Int), month(Int), day(Int), hour(Int), minute(Int), second(Int)
        case elapsedHours(Int), elapsedMinutes(Int), elapsedSeconds(Int)
        case subsecond(Int)
        case ampm(String)              // "AM/PM", "am/pm", "A/P", "a/p"
        /// Month or minute: settled once the section is read.
        case monthOrMinute(Int)
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: Parsed] = [:]

    static func of(_ code: String) -> Parsed {
        lock.lock()
        if let parsed = cache[code] { lock.unlock(); return parsed }
        lock.unlock()
        let parsed = Parsed(code: code)
        lock.lock()
        if cache.count > 4096 { cache.removeAll() }
        cache[code] = parsed
        lock.unlock()
        return parsed
    }

    init(code: String) {
        // A format code is short; one past any Excel allows (255) is cut, so formatting stays cheap.
        let chars = Array(code.prefix(1024))
        var sections: [Section] = []
        var current: [Character] = []
        var at = 0
        while at < chars.count {
            let c = chars[at]
            if c == "\"" {
                current.append(c)
                at += 1
                while at < chars.count, chars[at] != "\"" { current.append(chars[at]); at += 1 }
                if at < chars.count { current.append(chars[at]) }
            } else if c == "\\" || c == "_" || c == "*" {
                current.append(c)
                if at + 1 < chars.count { current.append(chars[at + 1]); at += 1 }
            } else if c == "[" {
                while at < chars.count, chars[at] != "]" { current.append(chars[at]); at += 1 }
                if at < chars.count { current.append(chars[at]) }
            } else if c == ";" {
                sections.append(Self.section(current))
                current = []
            } else {
                current.append(c)
            }
            at += 1
        }
        sections.append(Self.section(current))
        self.sections = Array(sections.prefix(4))
        var numeric = self.sections
        var textSection: Section?
        let textOnly: (Section) -> Bool = { $0.hasText && !$0.hasDigits && !$0.isDate && !$0.isGeneral }
        if numeric.count == 4 {
            textSection = numeric.removeLast()
        } else if let last = numeric.last, textOnly(last) {
            // "0.00;@": the last section is for text, and numbers have the rest ("@" alone: General).
            textSection = numeric.removeLast()
        }
        self.numeric = numeric
        self.textSection = textSection
    }

    static let colors: Set<String> = ["black", "blue", "cyan", "green", "magenta", "red", "white", "yellow"]
    static let namedColors: [String: UInt32] = ["black": 0x000000, "blue": 0x0000FF, "cyan": 0x00FFFF, "green": 0x00FF00,
                                                "magenta": 0xFF00FF, "red": 0xFF0000, "white": 0xFFFFFF, "yellow": 0xFFFF00]
    /// Stands in the text a format makes for where its fill goes; taken out of the text `text(of:)` gives.
    static let fillMark: Character = "\u{1F}"

    /// Stands before the character a `_x` pads the width of; the two are a space in the text `text(of:)` gives.
    static let padMark: Character = "\u{1E}"
    /// A `?` with no digit to show: a space as wide as a digit.
    static let digitSpace = String(padMark) + "0"

    static func unmarked(_ text: String) -> String {
        laidOut(text).text
    }

    /// The text without its marks, a space for each padding, and where the paddings (and what they're as wide as)
    /// and the fill are, in characters.
    static func laidOut(_ text: String) -> (text: String, paddings: [Int: Character], fill: Int?) {
        guard text.contains(where: { $0 == fillMark || $0 == padMark }) else { return (text, [:], nil) }
        var out = "", count = 0, paddings: [Int: Character] = [:], fill: Int? = nil
        var characters = text.makeIterator()
        while let c = characters.next() {
            switch c {
            case fillMark: if fill == nil { fill = count }
            case padMark:
                if let wide = characters.next() { paddings[count] = wide; out.append(" "); count += 1 }
            default: out.append(c); count += 1
            }
        }
        return (out, paddings, fill)
    }

    static func section(_ chars: [Character]) -> Section {
        var section = Section()
        var tokens: [Token] = []
        var at = 0
        func literal(_ text: String) {
            if case .literal(let before)? = tokens.last { tokens[tokens.count - 1] = .literal(before + text) } else {
                tokens.append(.literal(text))
            }
        }
        func run(of letter: Character) -> Int {
            var n = 0
            while at + n < chars.count, chars[at + n].lowercased() == String(letter) { n += 1 }
            return n
        }
        func matches(_ word: String) -> Bool {
            let w = Array(word)
            guard at + w.count <= chars.count else { return false }
            return String(chars[at ..< at + w.count]).lowercased() == word.lowercased()
        }
        while at < chars.count {
            let c = chars[at]
            switch c {
            case "\"":
                var text = ""
                at += 1
                while at < chars.count, chars[at] != "\"" { text.append(chars[at]); at += 1 }
                literal(text)
                at += 1
            case "\\":
                if at + 1 < chars.count { literal(String(chars[at + 1])) }
                at += 2
            case "_":
                if at + 1 < chars.count { literal(String(Parsed.padMark) + String(chars[at + 1])) } else { literal(" ") }
                at += 2
            case "*":
                // One fill a section: the mark is where the cell's spare width goes, as this character repeated.
                if section.fill == nil, at + 1 < chars.count { section.fill = chars[at + 1]; literal(String(Parsed.fillMark)) }
                at += 2
            case "[":
                var inner = ""
                at += 1
                while at < chars.count, chars[at] != "]" { inner.append(chars[at]); at += 1 }
                at += 1
                let lower = inner.lowercased()
                if !lower.isEmpty, lower.allSatisfy({ $0 == "h" }) {
                    tokens.append(.elapsedHours(lower.count)); section.isDate = true
                } else if !lower.isEmpty, lower.allSatisfy({ $0 == "m" }) {
                    tokens.append(.elapsedMinutes(lower.count)); section.isDate = true
                } else if !lower.isEmpty, lower.allSatisfy({ $0 == "s" }) {
                    tokens.append(.elapsedSeconds(lower.count)); section.isDate = true
                } else if inner.hasPrefix("$") {
                    // A currency and locale: "[$€-809]" shows "€"; "[$-F800]" is the system's long date.
                    let body = inner.dropFirst()
                    let symbol = body.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
                    let locale = body.contains("-") ? body.split(separator: "-").last.map(String.init)?.uppercased() : nil
                    if !symbol.isEmpty { literal(String(symbol)) }
                    if locale == "F800" { return Self.section(Array("dddd, mmmm d, yyyy")) }
                    if locale == "F400" { return Self.section(Array("h:mm:ss AM/PM")) }
                } else if let first = inner.first, "<>=".contains(first) {
                    var op = String(first)
                    var rest = inner.dropFirst()
                    if let next = rest.first, "<>=".contains(next) { op.append(next); rest = rest.dropFirst() }
                    if let value = Double(rest.trimmingCharacters(in: .whitespaces)) { section.condition = (op, value) }
                }
                // Colours ([Red], [Color12]) change nothing in text, but are kept for drawing.
                else if Self.colors.contains(lower) {
                    section.color = Self.namedColors[lower]
                } else if lower.hasPrefix("color"), let n = Int(lower.dropFirst(5)), (1...56).contains(n) {
                    section.color = XlsColor.palette[n + 7]
                }
            case "0", "#", "?":
                tokens.append(.digit(c)); section.hasDigits = true; at += 1
            case ".":
                // After seconds, ".0" to ".000" is part of a second.
                if section.isDate, at + 1 < chars.count, chars[at + 1] == "0" {
                    var n = 0
                    while at + 1 + n < chars.count, chars[at + 1 + n] == "0" { n += 1 }
                    tokens.append(.subsecond(min(n, 3)))
                    at += 1 + n
                } else {
                    tokens.append(.point); at += 1
                }
            case ",":
                tokens.append(.comma); at += 1
            case "%":
                tokens.append(.percent); literal("%"); at += 1
            case _ where (c == "E" || c == "e") && at + 1 < chars.count && (chars[at + 1] == "+" || chars[at + 1] == "-"):
                tokens.append(.exponent(plus: chars[at + 1] == "+")); at += 2
            case "/":
                tokens.append(.slash); at += 1
            case "@":
                tokens.append(.text); section.hasText = true; at += 1
            case _ where (c == "G" || c == "g") && matches("general"):
                tokens.append(.general); section.isGeneral = true; at += 7
            case _ where (c == "A" || c == "a") && matches("am/pm"):
                tokens.append(.ampm(String(chars[at ..< at + 5]))); section.isDate = true; at += 5
            case _ where (c == "A" || c == "a") && matches("a/p"):
                tokens.append(.ampm(String(chars[at ..< at + 3]))); section.isDate = true; at += 3
            case "y", "Y":
                let n = run(of: "y"); tokens.append(.year(n)); section.isDate = true; at += n
            case "m", "M":
                let n = run(of: "m"); tokens.append(.monthOrMinute(n)); section.isDate = true; at += n
            case "d", "D":
                let n = run(of: "d"); tokens.append(.day(n)); section.isDate = true; at += n
            case "h", "H":
                let n = run(of: "h"); tokens.append(.hour(n)); section.isDate = true; at += n
            case "s", "S":
                let n = run(of: "s"); tokens.append(.second(n)); section.isDate = true; at += n
            default:
                literal(String(c)); at += 1
            }
        }
        // "%" was kept as a literal too, in its place; the token only scales. A date section's other tokens are
        // shown as they're written.
        if section.isDate {
            tokens = tokens.map { token in
                switch token {
                case .digit(let c): .literal(String(c))
                case .point: .literal(".")
                case .comma: .literal(",")
                case .slash: .literal("/")
                case .exponent(let plus): .literal(plus ? "E+" : "E-")
                default: token
                }
            }
            section.hasDigits = false
        }
        // m is minutes straight after hours or before seconds, otherwise months.
        for (i, token) in tokens.enumerated() {
            guard case .monthOrMinute(let n) = token else { continue }
            var minute = false
            if n <= 2 {
                if let before = tokens[..<i].last(where: Self.isDatePart) {
                    switch before { case .hour, .elapsedHours: minute = true; default: break }
                }
                if let after = tokens[(i + 1)...].first(where: Self.isDatePart) {
                    switch after { case .second, .elapsedSeconds: minute = true; default: break }
                }
            }
            tokens[i] = minute ? .minute(n) : .month(n)
        }
        // A section of nothing but a colour or a condition ("[Red][<=100]") shows General; one of nothing at all
        // shows nothing.
        if tokens.isEmpty || tokens == [.literal(String(Parsed.fillMark))], !chars.isEmpty {
            tokens = [.general]
            section.isGeneral = true
        }
        section.tokens = tokens
        return section
    }

    static func isDatePart(_ token: Token) -> Bool {
        switch token {
        case .year, .month, .day, .hour, .minute, .second, .monthOrMinute, .elapsedHours, .elapsedMinutes,
             .elapsedSeconds: true
        default: false
        }
    }

    // MARK: Choosing a section

    func text(_ text: String) -> String { Self.unmarked(marked(text).text) }

    /// Text as its section shows it, with the fill's mark, and the section.
    func marked(_ text: String) -> (text: String, section: Section?) {
        // The text section, if there is one; otherwise text shows as it is.
        guard let section = textSection else { return (text, nil) }
        var out = ""
        for token in section.tokens {
            switch token {
            case .literal(let literal): out += literal
            case .text: out += text
            default: break
            }
        }
        return (out, section)
    }

    func number(_ value: Double, date1904: Bool, room: Int = 11) -> String {
        Self.unmarked(marked(value, date1904: date1904, room: room).text)
    }

    /// A number as its section shows it, with the fill's mark, and the section.
    func marked(_ value: Double, date1904: Bool, room: Int = 11) -> (text: String, section: Section?) {
        guard value.isFinite else { return ("#NUM!", nil) }
        // A format with only a text section ("@") shows numbers as General.
        guard !numeric.isEmpty else { return (Self.general(value, room: room), nil) }
        let (section, signed) = choose(value, numeric)
        guard let section else { return (Self.general(value, room: room), nil) }
        let v = signed ? value : abs(value)
        if section.isDate { return (Self.date(v, section, date1904: date1904), section) }
        return (Self.render(v, section, room: room), section)
    }

    /// The section a number is shown with, and whether its minus sign is shown (not in a section for negatives).
    func choose(_ value: Double, _ numeric: [Section]) -> (Section?, Bool) {
        if numeric.contains(where: { $0.condition != nil }) {
            for section in numeric {
                guard let (op, limit) = section.condition else { continue }
                let match: Bool = switch op {
                case "<": value < limit
                case "<=", "=<": value <= limit
                case ">": value > limit
                case ">=", "=>": value >= limit
                case "=": value == limit
                case "<>": value != limit
                default: false
                }
                if match { return (section, !(op.hasPrefix("<") && limit <= 0)) }
            }
            if let other = numeric.last(where: { $0.condition == nil }) { return (other, true) }
            return (nil, true)
        }
        switch numeric.count {
        case 1: return (numeric[0], true)
        case 2: return value < 0 ? (numeric[1], false) : (numeric[0], true)
        default: return value < 0 ? (numeric[1], false) : value == 0 ? (numeric[2], true) : (numeric[0], true)
        }
    }

    // MARK: General

    /// Excel's General: the number in at most `room` characters (11 at most), the minus sign apart. Written out in
    /// full where it fits; else rounded to fit, unless that shows fewer significant digits than scientific would
    /// ("0.0000001" in 9 characters, "1E-07" in 7; "1.23457E+11" in 11).
    static func general(_ value: Double, room: Int = 11) -> String {
        guard value.isFinite else { return "#NUM!" }
        if value == 0 { return "0" }
        let n = max(1, min(room, 11))
        let sign = value < 0 ? "-" : ""
        let digits = Digits(abs(value))
        let e = digits.point - 1
        func significant(_ text: String) -> Int {
            text.drop { $0 == "0" || $0 == "." }.filter(\.isNumber).count
        }
        // Fixed: as many decimals as the room leaves.
        var fixed: String?
        let integerDigits = max(1, e + 1)
        if integerDigits <= n {
            let decimals = max(0, n - integerDigits - 1)
            let (whole, fraction) = digits.rounded(decimals).fixed(decimals)
            if whole.count <= n {
                let trimmed = String(fraction.reversed().drop { $0 == "0" }.reversed())
                fixed = (whole.isEmpty ? "0" : whole) + (trimmed.isEmpty ? "" : "." + trimmed)
            }
        }
        // Scientific: a mantissa in what the exponent ("E+11", "E-100") leaves.
        var science: String?
        var exponent = e
        for _ in 0..<2 {
            let power = String(abs(exponent))
            let exponentText = "E" + (exponent < 0 ? "-" : "+") + (power.count < 2 ? "0" + power : power)
            let left = n - exponentText.count
            guard left >= 1 else { break }
            let decimals = left >= 3 ? left - 2 : 0
            let mantissa = digits.shifted(-exponent).rounded(decimals)
            if mantissa.point > 1 { exponent += 1; continue }   // 9.99… rounded up to 10
            let (whole, fraction) = mantissa.fixed(decimals)
            let trimmed = String(fraction.reversed().drop { $0 == "0" }.reversed())
            science = (whole.isEmpty ? "0" : whole) + (trimmed.isEmpty ? "" : "." + trimmed) + exponentText
            break
        }
        if let fixed, science == nil || significant(fixed) >= significant(String(science!.prefix { $0 != "E" })) {
            return sign + fixed
        }
        if let science { return sign + science }
        return String(repeating: "#", count: n)
    }

    static func scientific(_ digits: Digits, decimals: Int, trim: Bool, exponentDigits: Int) -> String {
        var exponent = digits.point - 1
        var mantissa = digits.shifted(-exponent).rounded(decimals)
        if mantissa.point > 1 { exponent += 1; mantissa = digits.shifted(-exponent).rounded(decimals) }
        var (whole, fraction) = mantissa.fixed(decimals)
        if trim { fraction = String(fraction.reversed().drop { $0 == "0" }.reversed()) }
        let power = String(abs(exponent))
        let padded = String(repeating: "0", count: max(0, exponentDigits - power.count)) + power
        return (whole.isEmpty ? "0" : whole) + (fraction.isEmpty ? "" : "." + fraction) + "E" + (exponent < 0 ? "-" : "+") + padded
    }

    // MARK: Numbers

    static func render(_ value: Double, _ section: Section, room: Int = 11) -> String {
        let tokens = section.tokens
        let negative = value < 0
        var v = abs(value)
        if section.isGeneral {
            var out = negative ? "-" : ""
            for token in tokens {
                if case .literal(let text) = token { out += text } else if case .general = token { out += general(v, room: room) }
            }
            return out
        }
        guard section.hasDigits else {
            // Only literals ("-" for zero in accounting formats): nothing of the number shows but its sign. An empty
            // section shows nothing at all.
            var out = ""
            for token in tokens { if case .literal(let text) = token { out += text } }
            return tokens.isEmpty ? "" : (negative ? "-" : "") + out
        }
        if let slash = tokens.firstIndex(of: .slash), fraction(tokens, slash) != nil {
            let (text, zero) = renderFraction(v, tokens, slash)
            return (negative && !zero ? "-" : "") + text
        }

        let exponentAt = tokens.firstIndex { if case .exponent = $0 { true } else { false } }
        let numberEnd = exponentAt ?? tokens.count
        let pointAt = tokens[..<numberEnd].firstIndex(of: .point)
        let integerEnd = pointAt ?? numberEnd

        // Commas: between digit placeholders, a thousands separator; after the last one, each divides by 1,000.
        var thousands = false
        var scale = 0
        for i in 0..<numberEnd where tokens[i] == .comma {
            let next = tokens[(i + 1)..<numberEnd].first { $0 != .comma }
            let before = tokens[..<i].last { $0 != .comma }
            let digitBefore = if case .digit? = before { true } else { false }
            let digitNext = if case .digit? = next { true } else { false }
            if digitNext, i < integerEnd, tokens[..<i].contains(where: { if case .digit = $0 { true } else { false } }) {
                thousands = true
            } else if digitBefore, !digitNext {
                scale += 1
            }
        }
        let percents = tokens.filter { $0 == .percent }.count
        for _ in 0..<min(percents, 10) { v *= 100 }
        for _ in 0..<min(scale, 10) { v /= 1000 }

        let integerPlaces = tokens[..<integerEnd].compactMap { if case .digit(let c) = $0 { c } else { nil } }
        let fractionPlaces: [Character] = pointAt.map { tokens[($0 + 1)..<numberEnd].compactMap { if case .digit(let c) = $0 { c } else { nil } } } ?? []
        let decimals = min(fractionPlaces.count, 30)

        var digits = Digits(v)
        var exponent = 0
        var zeroMantissa = false
        if exponentAt != nil {
            // The exponent is a multiple of the placeholders before the point, as Excel has it: one, any power;
            // three, engineering ("12.3E+3"); two, even powers ("01.23E+6", "12.35E+2", "50.00E-2"). Rounding a
            // mantissa up past its places moves the exponent on.
            let n = max(1, integerPlaces.count)
            if v != 0 {
                let e = digits.point - 1
                exponent = Int((Double(e) / Double(n)).rounded(.down)) * n
                digits = Digits(v).shifted(-exponent).rounded(decimals)
                if digits.point > n {
                    exponent += n
                    digits = Digits(v).shifted(-exponent).rounded(decimals)
                }
            } else {
                zeroMantissa = true
            }
        } else {
            digits = digits.rounded(decimals)
        }
        let (whole, fractionDigits) = digits.fixed(decimals)

        var out = ""
        // The integer part: placeholders filled from the right, the leftmost taking any digits left over.
        let wholeDigits = Array(whole)
        var placeIndex = 0
        let totalPlaces = integerPlaces.count
        func integerText(forPlace k: Int) -> String {
            // Digit k of the placeholders, counted from the left, of totalPlaces.
            let fromRight = totalPlaces - 1 - k
            var text = ""
            if k == 0, wholeDigits.count > totalPlaces {
                text = String(wholeDigits[0 ..< (wholeDigits.count - totalPlaces + 1)])
            } else if fromRight < wholeDigits.count {
                text = String(wholeDigits[wholeDigits.count - 1 - fromRight])
            } else {
                // Zero in scientific shows every place as "0" ("000.0E+0").
                switch zeroMantissa ? "0" : integerPlaces[k] {
                case "0": text = "0"
                case "?": text = Parsed.digitSpace
                default: text = ""
                }
            }
            guard thousands, text != Parsed.digitSpace else { return text }
            // Separators after each digit whose place from the right is a multiple of three.
            var withCommas = ""
            let count = text.count
            for (j, ch) in text.enumerated() {
                withCommas.append(ch)
                let position = fromRight + (count - 1 - j)
                if position > 0, position % 3 == 0, ch.isNumber { withCommas.append(",") }
            }
            return withCommas
        }
        var fractionIndex = 0
        let fractionChars = Array(fractionDigits)
        // Trailing zeros where the placeholder is # or ? go (or become spaces).
        var shownFraction: [String] = fractionChars.map { String($0) }
        var k = fractionPlaces.count - 1
        while k >= 0, k < shownFraction.count, shownFraction[k] == "0", fractionPlaces[k] != "0" {
            shownFraction[k] = fractionPlaces[k] == "?" ? Parsed.digitSpace : ""
            k -= 1
        }

        var exponentDigitsDone = false
        for (i, token) in tokens.enumerated() {
            switch token {
            case .literal(let text): out += text
            case .digit:
                if i < integerEnd {
                    out += integerText(forPlace: placeIndex)
                    placeIndex += 1
                } else if i < numberEnd {
                    if fractionIndex < shownFraction.count { out += shownFraction[fractionIndex] }
                    fractionIndex += 1
                } else if !exponentDigitsDone {
                    // The exponent's digits, all at the first placeholder after "E".
                    let places = tokens[i...].filter { if case .digit = $0 { true } else { false } }.count
                    let power = String(abs(exponent))
                    out += String(repeating: "0", count: max(0, places - power.count)) + power
                    exponentDigitsDone = true
                }
            case .point:
                if totalPlaces == 0 { out += whole }
                out += "."
            case .exponent(let plus):
                if totalPlaces == 0, pointAt == nil { out += whole }
                out += "E" + (exponent < 0 ? "-" : plus ? "+" : "")
            default: break
            }
        }
        if totalPlaces == 0, pointAt == nil, exponentAt == nil { out = whole + out }
        // A negative number that rounds to nothing loses its sign ("0.00", not "-0.00").
        let zero = whole.allSatisfy { $0 == "0" } && fractionDigits.allSatisfy { $0 == "0" }
        return (negative && !zero ? "-" : "") + out
    }

    /// For a fraction: the placeholders of its whole part, numerator and denominator (a number, or placeholders).
    struct Fraction {
        var whole: [Character]
        var wholeEnd: Int?          // the token after the whole part's last placeholder
        var numerator: [Character]
        var numeratorStart: Int
        var denominator: [Character]
        var fixed: Int?
        var end: Int
    }

    static func fraction(_ tokens: [Token], _ slash: Int) -> Fraction? {
        var start = slash
        while start > 0, case .digit = tokens[start - 1] { start -= 1 }
        guard start < slash else { return nil }
        let numerator = tokens[start..<slash].compactMap { if case .digit(let c) = $0 { c } else { nil } }
        var end = slash + 1
        var denominator: [Character] = []
        var fixed: Int?
        if end < tokens.count, case .literal(let text) = tokens[end], let first = text.first, first.isNumber {
            let number = text.prefix { $0.isNumber }
            fixed = Int(number)
            end += 1
        } else {
            while end < tokens.count, case .digit(let c) = tokens[end] { denominator.append(c); end += 1 }
        }
        guard fixed != nil || !denominator.isEmpty else { return nil }
        var wholeEnd: Int?
        var whole: [Character] = []
        if let last = tokens[..<start].lastIndex(where: { if case .digit = $0 { true } else { false } }) {
            wholeEnd = last + 1
            var first = last
            while first > 0, case .digit = tokens[first - 1] { first -= 1 }
            whole = tokens[first...last].compactMap { if case .digit(let c) = $0 { c } else { nil } }
        }
        return Fraction(whole: whole, wholeEnd: wholeEnd, numerator: numerator, numeratorStart: start,
                        denominator: denominator, fixed: fixed, end: end)
    }

    /// A fraction, and whether nothing of the number shows (so no minus sign either).
    static func renderFraction(_ value: Double, _ tokens: [Token], _ slash: Int) -> (String, Bool) {
        guard let f = fraction(tokens, slash) else { return (general(value), value == 0) }
        let mixed = f.wholeEnd != nil
        var whole = 0.0, numerator: Double, denominator: Double
        if let fixed = f.fixed, fixed > 0 {
            denominator = Double(fixed)
            if mixed {
                whole = value.rounded(.down)
                numerator = ((value - whole) * denominator).rounded()
                if numerator >= denominator { whole += 1; numerator -= denominator }
            } else {
                numerator = (value * denominator).rounded()
            }
        } else {
            let (p, q) = approximate(value, maxDenominator: pow(10, Double(min(f.denominator.count, 7))) - 1)
            denominator = q
            if mixed {
                whole = (p / q).rounded(.down)
                numerator = p - whole * q
            } else {
                numerator = p
            }
        }
        // An improper fraction's numerator past what Excel holds shows as "#"s: 2^31 for a denominator worked out,
        // and for a fixed one far less (somewhere between 4,938, shown, and 180,000, not; 65,535 is taken).
        if !mixed, numerator > (f.fixed != nil ? 65_535 : 2_147_483_647) {
            return (String(repeating: "#", count: 11), false)
        }
        let blankFraction = numerator == 0 && mixed
        func pad(_ number: Double, _ places: [Character], showZero: Bool) -> String {
            let text = number == 0 && !showZero && places.first != "0" && !places.isEmpty ? "" : integer((number))
            if text.count >= places.count { return text }
            return places.dropLast(text.count).map { $0 == "0" ? "0" : $0 == "?" ? Parsed.digitSpace : "" }.joined() + text
        }
        var out = ""
        var i = 0
        var wholeDone = false
        while i < tokens.count {
            let token = tokens[i]
            if i == f.numeratorStart {
                if blankFraction {
                    out += String(repeating: " ", count: f.numerator.count + 1 + max(f.denominator.count, String(f.fixed ?? 0).count))
                } else {
                    // Without a whole part, a numerator of 0 is shown ("0/1").
                    out += pad(numerator, f.numerator, showZero: !mixed) + "/"
                    if let fixed = f.fixed { out += String(fixed) } else {
                        let d = integer((denominator))
                        out += d + String(repeating: " ", count: max(0, f.denominator.count - d.count))
                    }
                }
                i = f.end
                continue
            }
            switch token {
            case .literal(let text):
                out += (blankFraction && i > (f.wholeEnd ?? 0) && i < f.numeratorStart) ? String(repeating: " ", count: text.count) : text
            case .digit:
                if !wholeDone, let wholeEnd = f.wholeEnd, i < wholeEnd {
                    let places = f.whole
                    let text = whole == 0 && numerator != 0 ? "" : integer((whole))
                    out += text.count >= places.count ? text : places.dropLast(text.count).map { $0 == "0" ? "0" : $0 == "?" ? Parsed.digitSpace : "" }.joined() + text
                    wholeDone = true
                    i = wholeEnd
                    continue
                }
            default: break
            }
            i += 1
        }
        // A mixed fraction keeps a minus sign though nothing shows ("-0    "); "0/1" without a whole part doesn't.
        return (out, !mixed && numerator == 0)
    }

    /// A whole number's digits, however large (an `Int` can't hold 1e300).
    static func integer(_ value: Double) -> String {
        let (whole, _) = Digits(value.rounded()).fixed(0)
        return whole.isEmpty ? "0" : whole
    }

    /// The fraction Excel shows for x with a denominator no larger than this: the last convergent of its continued
    /// fraction that fits, not the closest fraction there is (π in "??/??" is 22/7, not 311/99).
    static func approximate(_ x: Double, maxDenominator limit: Double) -> (Double, Double) {
        guard x.isFinite, x >= 0, limit >= 1 else { return (0, 1) }
        var b = x
        var (p2, p1, p) = (0.0, 1.0, 0.0)
        var (q2, q1, q) = (1.0, 0.0, 0.0)
        var steps = 0
        while q1 < limit, steps < 64 {
            let a = b.rounded(.down)
            p = a * p1 + p2
            q = a * q1 + q2
            if b - a < 0.000_000_05 { break }
            b = 1 / (b - a)
            (p2, p1) = (p1, p)
            (q2, q1) = (q1, q)
            steps += 1
        }
        if q > limit { if q1 > limit { (p, q) = (p2, q2) } else { (p, q) = (p1, q1) } }
        return q > 0 ? (p, q) : (0, 1)
    }

    // MARK: Dates

    static let monthNames = ["January", "February", "March", "April", "May", "June", "July", "August", "September",
                             "October", "November", "December"]
    static let dayNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]

    static func date(_ value: Double, _ section: Section, date1904: Bool) -> String {
        let tokens = section.tokens
        // A count of one unit alone ("[s]", "[mm]") is a number: negative or past 9999 alike, rounded to the unit.
        let parts = tokens.filter { isDatePart($0) || $0 == .subsecond(1) || $0 == .subsecond(2) || $0 == .subsecond(3) }
        if parts.count == 1 {
            let perDay: Double? = switch parts[0] {
            case .elapsedHours: 24
            case .elapsedMinutes: 1440
            case .elapsedSeconds: 86400
            default: nil
            }
            if let perDay {
                // Rounded to the second, then whole minutes or hours counted, as Excel does.
                let seconds = (abs(value) * 86400).rounded(.toNearestOrAwayFromZero)
                let count = (seconds / (86400 / perDay)).rounded(.down)
                var out = count > 0 && value < 0 ? "-" : ""
                for token in tokens {
                    switch token {
                    case .literal(let text): out += text
                    case .elapsedHours(let n), .elapsedMinutes(let n), .elapsedSeconds(let n):
                        let digits = integer(count)
                        out += String(repeating: "0", count: max(0, n - digits.count)) + digits
                    default: break
                    }
                }
                return out
            }
        }
        // Excel shows a date it can't (before its epoch, after 9999) as hashes.
        guard value >= 0, value < 2_958_466 else { return String(repeating: "#", count: 11) }
        let precision = tokens.reduce(0) { if case .subsecond(let n) = $1 { max($0, n) } else { $0 } }
        let unit = pow(10, Double(precision))
        let ticks = (value * 86400 * unit).rounded()
        let perDay = 86400 * unit
        let days = Int((ticks / perDay).rounded(.down))
        let timeTicks = ticks - Double(days) * perDay
        let totalSeconds = Int((timeTicks / unit).rounded(.down))
        let subsecond = Int(timeTicks - Double(totalSeconds) * unit)
        let hour = totalSeconds / 3600, minute = totalSeconds / 60 % 60, second = totalSeconds % 60
        let (year, month, day, weekday) = civil(days, date1904: date1904)
        let twelveHour = tokens.contains { if case .ampm = $0 { true } else { false } }
        let allSeconds = Int((ticks / unit).rounded(.down))

        func padded(_ n: Int, _ width: Int) -> String {
            let text = String(n)
            return String(repeating: "0", count: max(0, width - text.count)) + text
        }
        var out = ""
        for token in tokens {
            switch token {
            case .literal(let text): out += text
            case .year(let n): out += n <= 2 ? padded(year % 100, 2) : padded(year, 4)
            case .month(let n):
                switch n {
                case 1: out += String(month)
                case 2: out += padded(month, 2)
                case 3: out += String(monthNames[month - 1].prefix(3))
                case 5: out += String(monthNames[month - 1].prefix(1))
                default: out += monthNames[month - 1]
                }
            case .day(let n):
                switch n {
                case 1: out += String(day)
                case 2: out += padded(day, 2)
                case 3: out += String(dayNames[weekday].prefix(3))
                default: out += dayNames[weekday]
                }
            case .hour(let n):
                let h = twelveHour ? (hour % 12 == 0 ? 12 : hour % 12) : hour
                out += n >= 2 ? padded(h, 2) : String(h)
            case .minute(let n): out += n >= 2 ? padded(minute, 2) : String(minute)
            case .second(let n): out += n >= 2 ? padded(second, 2) : String(second)
            case .elapsedHours(let n): out += padded(allSeconds / 3600, n)
            case .elapsedMinutes(let n): out += padded(allSeconds / 60, n)
            case .elapsedSeconds(let n): out += padded(allSeconds, n)
            case .subsecond(let n):
                let digits = padded(subsecond, precision)
                out += "." + digits.prefix(n)
            case .ampm(let style):
                let pm = hour >= 12
                let lower = style.first?.isLowercase ?? false
                let text = style.count == 3 ? (pm ? "P" : "A") : (pm ? "PM" : "AM")
                out += lower ? text.lowercased() : text
            default: break
            }
        }
        return out
    }

    /// A day count as year, month, day and weekday (0 Sunday), as Excel counts: in the 1900 system, day 0 is
    /// "January 0" and day 60 is 29 February 1900.
    static func civil(_ days: Int, date1904: Bool) -> (Int, Int, Int, Int) {
        if date1904 {
            let (y, m, d) = fromDays(days - 24107)
            return (y, m, d, ((days + 5) % 7 + 7) % 7)
        }
        let weekday = ((days + 6) % 7 + 7) % 7
        if days == 0 { return (1900, 1, 0, weekday) }
        if days == 60 { return (1900, 2, 29, weekday) }
        let (y, m, d) = fromDays(days - 25569 + (days < 60 ? 1 : 0))
        return (y, m, d, weekday)
    }

    /// Days since 1970-01-01 as a date on the Gregorian calendar (Howard Hinnant's algorithm).
    static func fromDays(_ z0: Int) -> (Int, Int, Int) {
        let z = z0 + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        return (yoe + era * 400 + (m <= 2 ? 1 : 0), m, d)
    }
}

/// A number as Excel holds it for showing: its 15 significant digits, so that rounding goes as Excel's does (2.675 to
/// two places is 2.68, where the binary double is a hair under and printf gives 2.67).
struct Digits {
    /// Significant digits, no leading or trailing zeros.
    var digits: [UInt8]
    /// Where the point goes: the value is 0.d1d2d3… × 10^point.
    var point: Int

    init(_ value: Double) {
        let v = abs(value)
        guard v > 0, v.isFinite else { digits = []; point = 0; return }
        // d.dddddddddddddde±x: snprintf, as String(format:) costs many times more.
        var buffer = [CChar](repeating: 0, count: 32)
        let count = withVaList([v]) { vsnprintf(&buffer, 32, "%.14e", $0) }
        var ds: [UInt8] = []
        ds.reserveCapacity(15)
        var exponent = 0, sign = 1, inExponent = false
        for i in 0..<Int(max(0, min(count, 31))) {
            let c = UInt8(bitPattern: buffer[i])
            if inExponent {
                if c == UInt8(ascii: "-") { sign = -1 } else if c >= 48, c <= 57 { exponent = exponent * 10 + Int(c - 48) }
            } else if c == UInt8(ascii: "e") {
                inExponent = true
            } else if c >= 48, c <= 57 {
                ds.append(c - 48)
            }
        }
        while ds.last == 0 { ds.removeLast() }
        digits = ds
        point = sign * exponent + 1
    }

    init(digits: [UInt8], point: Int) {
        var ds = digits
        var p = point
        while ds.first == 0 { ds.removeFirst(); p -= 1 }
        while ds.last == 0 { ds.removeLast() }
        self.digits = ds
        self.point = ds.isEmpty ? 0 : p
    }

    func shifted(_ places: Int) -> Digits {
        Digits(digits: digits, point: point + places)
    }

    /// Rounded to this many places after the point, halves away from zero.
    func rounded(_ decimals: Int) -> Digits {
        let keep = point + decimals
        if keep >= digits.count { return self }
        if keep < 0 { return Digits(digits: [], point: 0) }
        var kept = Array(digits[..<keep])
        if digits[keep] >= 5 {
            var i = kept.count - 1
            while i >= 0 {
                if kept[i] == 9 { kept[i] = 0; i -= 1 } else { kept[i] += 1; break }
            }
            if i < 0 { kept.insert(1, at: 0); return Digits(digits: kept, point: point + 1) }
        }
        return Digits(digits: kept, point: point)
    }

    /// The whole part's digits ("" for none) and exactly `decimals` digits after the point.
    func fixed(_ decimals: Int) -> (String, String) {
        var whole = ""
        if point > 0 {
            for i in 0..<point { whole.append(Character(Unicode.Scalar(48 + (i < digits.count ? digits[i] : 0)))) }
        }
        var fraction = ""
        for k in 0..<decimals {
            let i = point + k
            fraction.append(Character(Unicode.Scalar(48 + (i >= 0 && i < digits.count ? digits[i] : 0))))
        }
        return (whole, fraction)
    }
}

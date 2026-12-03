import Foundation

/// A part's XML read as a stream of tags and text, without building a tree: a sheet of a million cells is a million
/// small elements, and a tree of them costs many times the part's size. Written here rather than taken from
/// Foundation's `XMLParser` so that it runs alike everywhere, keeps white space as it is, and can't be led anywhere:
/// a DOCTYPE is refused (so there are no entities but XML's five and character references), and nothing recurses,
/// so a part nested however deep can't exhaust the stack.
///
/// Names are matched by their local part (`x:c` and `c` alike): SpreadsheetML is written with and without prefixes,
/// and in its transitional and strict namespaces, and no part Excel writes uses one local name for two things.
struct XMLScanner {
    enum Event {
        case start(Tag)
        /// An element's end; an element that closes itself (`<c/>`) gives a start and then an end.
        case end(Substring)
        case text(String)
    }

    struct Tag {
        /// The name without its prefix.
        let name: Substring
        let attributes: [(name: Substring, prefixed: Bool, value: String)]

        /// The attribute with this local name and no prefix.
        func attr(_ local: String) -> String? {
            attributes.first { !$0.prefixed && $0.name == local }?.value
        }

        /// The attribute with this local name and a prefix (`r:id`, whatever the prefix is called).
        func prefixedAttr(_ local: String) -> String? {
            attributes.first { $0.prefixed && $0.name == local }?.value
        }
    }

    struct Malformed: Error {}

    private let bytes: [UInt8]
    private var at = 0
    /// Ends still to give for elements that closed themselves.
    private var pendingEnd: Substring?

    init(_ data: Data) throws {
        var bytes = [UInt8](data)
        // UTF-16, which Excel doesn't write but the format allows, read as UTF-8; a UTF-8 BOM dropped.
        if bytes.count >= 2, (bytes[0] == 0xFF && bytes[1] == 0xFE) || (bytes[0] == 0xFE && bytes[1] == 0xFF) {
            let text = String(data: data, encoding: .utf16) ?? ""
            bytes = Array(text.utf8)
        } else if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF {
            bytes.removeFirst(3)
        }
        if Self.contains(bytes, Array("<!DOCTYPE".utf8)) { throw Malformed() }
        self.bytes = bytes
    }

    static func contains(_ bytes: [UInt8], _ needle: [UInt8]) -> Bool {
        guard bytes.count >= needle.count, let first = needle.first else { return false }
        var at = 0
        let last = bytes.count - needle.count
        while at <= last {
            if bytes[at] == first {
                var match = true
                for k in 1..<needle.count where bytes[at + k] != needle[k] { match = false; break }
                if match { return true }
            }
            at += 1
        }
        return false
    }

    mutating func next() throws -> Event? {
        if let end = pendingEnd {
            pendingEnd = nil
            return .end(end)
        }
        while at < bytes.count {
            if bytes[at] != UInt8(ascii: "<") {
                let start = at
                while at < bytes.count, bytes[at] != UInt8(ascii: "<") { at += 1 }
                return .text(try Self.decode(bytes[start..<at], attribute: false))
            }
            guard at + 1 < bytes.count else { throw Malformed() }
            switch bytes[at + 1] {
            case UInt8(ascii: "?"):
                guard let close = find(Array("?>".utf8), from: at + 2) else { throw Malformed() }
                at = close + 2
            case UInt8(ascii: "!"):
                if starts(with: "<!--") {
                    guard let close = find(Array("-->".utf8), from: at + 4) else { throw Malformed() }
                    at = close + 3
                } else if starts(with: "<![CDATA[") {
                    guard let close = find(Array("]]>".utf8), from: at + 9) else { throw Malformed() }
                    let text = String(decoding: bytes[(at + 9)..<close], as: UTF8.self)
                    at = close + 3
                    return .text(text.replacingOccurrences(of: "\r\n", with: "\n"))
                } else {
                    throw Malformed()
                }
            case UInt8(ascii: "/"):
                var end = at + 2
                while end < bytes.count, bytes[end] != UInt8(ascii: ">") { end += 1 }
                guard end < bytes.count else { throw Malformed() }
                let name = Self.local(String(decoding: bytes[(at + 2)..<end], as: UTF8.self)
                    .trimmingCharacters(in: .whitespaces))
                at = end + 1
                return .end(name)
            default:
                return .start(try startTag())
            }
        }
        return nil
    }

    private func starts(with text: String) -> Bool {
        let needle = Array(text.utf8)
        guard at + needle.count <= bytes.count else { return false }
        for k in 0..<needle.count where bytes[at + k] != needle[k] { return false }
        return true
    }

    private func find(_ needle: [UInt8], from: Int) -> Int? {
        var at = from
        while at + needle.count <= bytes.count {
            if bytes[at] == needle[0] {
                var match = true
                for k in 1..<needle.count where bytes[at + k] != needle[k] { match = false; break }
                if match { return at }
            }
            at += 1
        }
        return nil
    }

    private static func isSpace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D
    }

    private static func local(_ name: String) -> Substring {
        if let colon = name.lastIndex(of: ":") { return name[name.index(after: colon)...] }
        return name[...]
    }

    private mutating func startTag() throws -> Tag {
        at += 1
        let nameStart = at
        while at < bytes.count, !Self.isSpace(bytes[at]), bytes[at] != UInt8(ascii: ">"), bytes[at] != UInt8(ascii: "/") {
            at += 1
        }
        guard at > nameStart else { throw Malformed() }
        let name = Self.local(String(decoding: bytes[nameStart..<at], as: UTF8.self))
        var attributes: [(name: Substring, prefixed: Bool, value: String)] = []
        while true {
            while at < bytes.count, Self.isSpace(bytes[at]) { at += 1 }
            guard at < bytes.count else { throw Malformed() }
            if bytes[at] == UInt8(ascii: ">") {
                at += 1
                return Tag(name: name, attributes: attributes)
            }
            if bytes[at] == UInt8(ascii: "/") {
                guard at + 1 < bytes.count, bytes[at + 1] == UInt8(ascii: ">") else { throw Malformed() }
                at += 2
                pendingEnd = name
                return Tag(name: name, attributes: attributes)
            }
            let attributeStart = at
            while at < bytes.count, bytes[at] != UInt8(ascii: "="), !Self.isSpace(bytes[at]), bytes[at] != UInt8(ascii: ">") {
                at += 1
            }
            let qualified = String(decoding: bytes[attributeStart..<at], as: UTF8.self)
            while at < bytes.count, Self.isSpace(bytes[at]) { at += 1 }
            guard at < bytes.count, bytes[at] == UInt8(ascii: "=") else { throw Malformed() }
            at += 1
            while at < bytes.count, Self.isSpace(bytes[at]) { at += 1 }
            guard at < bytes.count, bytes[at] == UInt8(ascii: "\"") || bytes[at] == UInt8(ascii: "'") else {
                throw Malformed()
            }
            let quote = bytes[at]
            at += 1
            let valueStart = at
            while at < bytes.count, bytes[at] != quote { at += 1 }
            guard at < bytes.count else { throw Malformed() }
            let value = try Self.decode(bytes[valueStart..<at], attribute: true)
            at += 1
            // Namespace declarations aren't attributes of the document.
            if qualified == "xmlns" || qualified.hasPrefix("xmlns:") { continue }
            let colon = qualified.lastIndex(of: ":")
            attributes.append((name: Self.local(qualified), prefixed: colon != nil, value: value))
        }
    }

    /// Text or an attribute's value with its references turned into characters. Line ends are made "\n", as XML
    /// has them; in an attribute, white space written as such becomes a space (but not when written as a reference).
    static func decode(_ slice: ArraySlice<UInt8>, attribute: Bool) throws -> String {
        guard slice.contains(where: { $0 == UInt8(ascii: "&") || $0 == 0x0D || (attribute && ($0 == 0x0A || $0 == 0x09)) })
        else { return String(decoding: slice, as: UTF8.self) }
        var out: [UInt8] = []
        out.reserveCapacity(slice.count)
        var at = slice.startIndex
        while at < slice.endIndex {
            let byte = slice[at]
            if byte == 0x0D {
                out.append(attribute ? 0x20 : 0x0A)
                at += 1
                if at < slice.endIndex, slice[at] == 0x0A { at += 1 }
                continue
            }
            if attribute, byte == 0x0A || byte == 0x09 {
                out.append(0x20)
                at += 1
                continue
            }
            guard byte == UInt8(ascii: "&") else { out.append(byte); at += 1; continue }
            guard let semicolon = slice[at...].firstIndex(of: UInt8(ascii: ";")), semicolon - at <= 12 else {
                throw Malformed()
            }
            let name = String(decoding: slice[(at + 1)..<semicolon], as: UTF8.self)
            switch name {
            case "lt": out.append(UInt8(ascii: "<"))
            case "gt": out.append(UInt8(ascii: ">"))
            case "amp": out.append(UInt8(ascii: "&"))
            case "quot": out.append(UInt8(ascii: "\""))
            case "apos": out.append(UInt8(ascii: "'"))
            default:
                guard name.hasPrefix("#") else { throw Malformed() }
                let number = name.hasPrefix("#x") ? UInt32(name.dropFirst(2), radix: 16) : UInt32(name.dropFirst(), radix: 10)
                let scalar = number.flatMap(Unicode.Scalar.init) ?? "\u{FFFD}"
                out.append(contentsOf: Array(String(Character(scalar)).utf8))
            }
            at = semicolon + 1
        }
        return String(decoding: out, as: UTF8.self)
    }
}

/// SpreadsheetML's escape for characters XML can't hold (`_x000D_` for a carriage return, `_x005F_` for "_"), undone.
func unescapeXString(_ text: String) -> String {
    guard text.contains("_x") else { return text }
    var out = ""
    out.reserveCapacity(text.count)
    let scalars = Array(text.unicodeScalars)
    var at = 0
    while at < scalars.count {
        if scalars[at] == "_", at + 6 < scalars.count, scalars[at + 1] == "x", scalars[at + 6] == "_" {
            let hex = String(String.UnicodeScalarView(scalars[(at + 2)..<(at + 6)]))
            if let value = UInt32(hex, radix: 16), let scalar = Unicode.Scalar(value) {
                out.unicodeScalars.append(scalar)
                at += 7
                continue
            }
        }
        out.unicodeScalars.append(scalars[at])
        at += 1
    }
    return out
}

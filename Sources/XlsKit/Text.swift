import CoreGraphics
import CoreText
import Foundation

/// Text set as Excel for the Mac sets it: CoreText's glyphs, each advanced by a whole point (Excel rounds every
/// glyph's width, so text measures and spaces as it does there), broken into lines at spaces and line breaks.
/// With rounding off, CoreText's own advances.
struct SetText {
    struct Glyph {
        let glyph: CGGlyph
        var advance: CGFloat
        let run: Int                    // which of `fonts`
        let character: Character?       // the character it starts, if it starts one
        let index: Int?                 // and that character's place in the runs' text
        var padding = false             // a format's padding: a space that isn't trimmed from a line's end
    }

    var glyphs: [Glyph] = []
    var fonts: [(ct: CTFont, style: XlsLayout.Font)] = []
    /// The tallest ascent and descent of the fonts used.
    var ascent: CGFloat = 0
    var descent: CGFloat = 0

    /// `paddings` are spaces, by character across the runs, to be as wide as the character given (a format's `_x`).
    init(_ runs: [XlsLayout.Run], scale: CGFloat = 1, rounded: Bool, paddings: [Int: Character] = [:], measure: inout Measure) {
        var base = 0                                // characters in the runs before this one
        for run in runs {
            defer { base += run.text.count }
            if run.text.isEmpty { continue }
            let ct = measure.ctFont(run.font.drawn, scale: scale)
            let index = fonts.count
            fonts.append((ct, run.font))
            ascent = max(ascent, CTFontGetAscent(ct))
            descent = max(descent, CTFontGetDescent(ct))
            // Characters CoreText would draw with another font (a font's missing glyphs) come out in that font.
            let line = CTLineCreateWithAttributedString(measure.attributed([run], scale: scale))
            let utf16 = Array(run.text.utf16)
            // Where each character starts, in UTF-16.
            var starts: [Int: Character] = [:]
            var counts: [Int: Int] = [:]           // UTF-16 offset to character offset across the runs
            var offset = 0
            for (n, character) in run.text.enumerated() {
                starts[offset] = character
                counts[offset] = base + n
                offset += character.utf16.count
            }
            for ctRun in (CTLineGetGlyphRuns(line) as? [CTRun]) ?? [] {
                let count = CTRunGetGlyphCount(ctRun)
                guard count > 0 else { continue }
                var runGlyphs = [CGGlyph](repeating: 0, count: count)
                var advances = [CGSize](repeating: .zero, count: count)
                var indices = [CFIndex](repeating: 0, count: count)
                CTRunGetGlyphs(ctRun, CFRange(), &runGlyphs)
                CTRunGetAdvances(ctRun, CFRange(), &advances)
                CTRunGetStringIndices(ctRun, CFRange(), &indices)
                // The run's own font, which may be a stand-in for some characters.
                let attributes = CTRunGetAttributes(ctRun) as NSDictionary
                let runFont = attributes[kCTFontAttributeName as String].map { $0 as! CTFont } ?? ct
                var fontIndex = index
                if CFEqual(runFont, ct) == false {
                    fontIndex = fonts.count
                    fonts.append((runFont, run.font))
                    ascent = max(ascent, CTFontGetAscent(runFont))
                    descent = max(descent, CTFontGetDescent(runFont))
                }
                for i in 0..<count {
                    var width = advances[i].width
                    let padded = counts[indices[i]].flatMap { paddings[$0] } != nil
                    if let n = counts[indices[i]], let wide = paddings[n] {
                        // A padding: the width of the character it pads for.
                        let characters = Array(String(wide).utf16)
                        var glyphs = [CGGlyph](repeating: 0, count: characters.count)
                        var sizes = [CGSize](repeating: .zero, count: characters.count)
                        CTFontGetGlyphsForCharacters(runFont, characters, &glyphs, characters.count)
                        CTFontGetAdvancesForGlyphs(runFont, .horizontal, glyphs, &sizes, characters.count)
                        width = sizes.reduce(0) { $0 + $1.width }
                    }
                    let at = indices[i]
                    let character = at < utf16.count ? starts[at] : nil
                    // A line break takes no room on a line it doesn't break (text not wrapped).
                    if character == "\n" || character == "\r\n" || character == "\r" { width = 0 }
                    let advance = rounded ? width.rounded() : width
                    glyphs.append(Glyph(glyph: runGlyphs[i], advance: advance, run: fontIndex, character: character,
                                        index: character == nil ? nil : counts[at], padding: padded))
                }
            }
        }
    }

    var width: CGFloat { glyphs.reduce(0) { $0 + $1.advance } }

    func width(_ range: Range<Int>) -> CGFloat { glyphs[range].reduce(0) { $0 + $1.advance } }

    /// Lines wrapped to a width: at spaces where it can, inside a word too long for a line, and at every line break.
    /// Spaces at a line's end don't count against it.
    func lines(width room: CGFloat) -> [Range<Int>] {
        var lines: [Range<Int>] = []
        var start = 0
        var used: CGFloat = 0
        var lastSpace: Int? = nil              // the last space on the line so far
        var i = 0
        while i < glyphs.count {
            let g = glyphs[i]
            if g.character == "\n" || g.character == "\r\n" || g.character == "\r" {
                lines.append(start..<i)
                start = i + 1; used = 0; lastSpace = nil; i += 1
                continue
            }
            let isSpace = g.character == " "
            if !isSpace, used + g.advance > room, i > start {
                if let space = lastSpace {
                    lines.append(start..<space)
                    start = space + 1
                } else {
                    lines.append(start..<i)
                    start = i
                }
                used = width(start..<i)
                lastSpace = nil
                continue
            }
            if isSpace { lastSpace = i }
            used += g.advance
            i += 1
        }
        lines.append(start..<glyphs.count)
        return lines
    }

    /// The width of a line without the spaces at its end.
    func trimmedWidth(_ range: Range<Int>) -> CGFloat {
        var end = range.upperBound
        while end > range.lowerBound, glyphs[end - 1].character == " ", !glyphs[end - 1].padding { end -= 1 }
        return width(range.lowerBound..<end)
    }

    /// Draws a line's glyphs from a baseline origin, in a context whose y runs upwards: underlines and
    /// strikethroughs too, as Excel draws them.
    func draw(_ range: Range<Int>, at origin: CGPoint, extra: [Int: CGFloat] = [:], in context: CGContext) {
        var x = origin.x
        var at = range.lowerBound
        while at < range.upperBound {
            let run = glyphs[at].run
            var end = at
            var positions: [CGPoint] = []
            var ids: [CGGlyph] = []
            let startX = x
            while end < range.upperBound, glyphs[end].run == run {
                let character = glyphs[end].character
                if character != "\n", character != "\r\n", character != "\r", !glyphs[end].padding {
                    ids.append(glyphs[end].glyph)
                    positions.append(CGPoint(x: x, y: origin.y + Self.shift(fonts[run].style, fonts[run].ct)))
                }
                x += glyphs[end].advance + (extra[end] ?? 0)
                end += 1
            }
            let (ct, style) = fonts[run]
            context.setFillColor(cgColor(style.color))
            CTFontDrawGlyphs(ct, ids, positions, ids.count, context)
            // Underline and strikethrough, across the run's glyphs.
            let thickness = max(0.5, CTFontGetUnderlineThickness(ct))
            context.setStrokeColor(cgColor(style.color))
            context.setLineWidth(thickness)
            let under = origin.y + CTFontGetUnderlinePosition(ct)
            switch style.underline {
            case .none: break
            case .single, .singleAccounting:
                context.strokeLineSegments(between: [CGPoint(x: startX, y: under), CGPoint(x: x, y: under)])
            case .double, .doubleAccounting:
                for dy in [0, -2 * thickness] {
                    context.strokeLineSegments(between: [CGPoint(x: startX, y: under + dy), CGPoint(x: x, y: under + dy)])
                }
            }
            if style.strike {
                let through = origin.y + CTFontGetXHeight(ct) / 2
                context.strokeLineSegments(between: [CGPoint(x: startX, y: through), CGPoint(x: x, y: through)])
            }
            at = end
        }
    }

    /// How far a superscript rises or a subscript falls.
    static func shift(_ style: XlsLayout.Font, _ ct: CTFont) -> CGFloat {
        style.rise * CTFontGetSize(ct) / CGFloat(style.drawnSize)
    }
}

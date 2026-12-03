import Foundation
import CoreGraphics
import CoreText
import ImageIO

extension XlsLayout {
    // MARK: Drawing

    /// Draws the layout at the context's origin, a point to a unit: fills, gridlines, text, borders, the red corner of
    /// a comment, and the headings if laid out with them. The background is left as it is. `flipped` says the
    /// context's y runs downwards (UIKit's, a flipped NSView's); a bitmap's or PDF's runs upwards.
    public func draw(in context: CGContext, flipped: Bool = false) {
        context.saveGState()
        defer { context.restoreGState() }
        if !flipped {
            context.translateBy(x: 0, y: size.height)
            context.scaleBy(x: 1, y: -1)
        }
        var measure = Measure()
        for cell in cells {
            guard let fill = cell.fill else { continue }
            context.setFillColor(cgColor(fill))
            context.fill(cell.frame)
        }
        stroke(gridLines, in: context)
        if headings != .zero { drawHeadings(in: context, measure: &measure) }
        for cell in cells where !cell.runs.isEmpty {
            drawText(of: cell, in: context, measure: &measure)
        }
        stroke(borders, in: context)
        context.setFillColor(cgColor(0xFF0000))
        for cell in cells where cell.hasComment {
            let corner = min(4.5, cell.frame.width / 2, cell.frame.height / 2)
            context.beginPath()
            context.move(to: CGPoint(x: cell.frame.maxX - corner, y: cell.frame.minY))
            context.addLine(to: CGPoint(x: cell.frame.maxX, y: cell.frame.minY))
            context.addLine(to: CGPoint(x: cell.frame.maxX, y: cell.frame.minY + corner))
            context.closePath()
            context.fillPath()
        }
    }

    /// The layout as a PNG, `scale` pixels to a point, on white (or `background`, nil for none).
    public func png(scale: CGFloat = 2, background: UInt32? = 0xFFFFFF) -> Data? {
        let width = Int((size.width * scale).rounded(.up)), height = Int((size.height * scale).rounded(.up))
        guard width > 0, height > 0, width.multipliedReportingOverflow(by: height).partialValue < 200_000_000,
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        if let background {
            context.setFillColor(cgColor(background))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        context.scaleBy(x: scale, y: scale)
        draw(in: context)
        guard let image = context.makeImage() else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// Room between a cell's edge and its text: Excel's three pixels.
    static let textInset: CGFloat = 2.25

    private func drawText(of cell: Cell, in context: CGContext, measure: inout Measure) {
        context.saveGState()
        defer { context.restoreGState() }
        let clip = cell.textFrame
        context.clip(to: clip)
        // CoreText draws upwards: work in the frame's own space, its origin at the bottom left.
        let frame = cell.frame
        context.translateBy(x: frame.minX, y: frame.maxY)
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = .identity
        let inset = Self.textInset
        let alignment: CTTextAlignment = switch cell.horizontal {
        case .left, .fill: .left
        case .center: .center
        case .right: .right
        case .justify: .justified
        }
        let text = measure.attributed(cell.runs, scale: cell.scale, alignment: alignment, wraps: cell.wraps)
        if cell.wraps {
            let width = max(1, frame.width - 2 * inset - cell.indent)
            let setter = CTFramesetterCreateWithAttributedString(text)
            let fit = CTFramesetterSuggestFrameSizeWithConstraints(setter, CFRange(), nil,
                                                                   CGSize(width: width, height: .greatestFiniteMagnitude), nil)
            let height = fit.height
            let y: CGFloat = switch cell.vertical {
            case .top: frame.height - inset - height
            case .center: (frame.height - height) / 2
            case .bottom: inset
            }
            let x = inset + (cell.horizontal == .right ? 0 : cell.indent)
            let path = CGPath(rect: CGRect(x: x, y: y, width: width, height: height + 1), transform: nil)
            CTFrameDraw(CTFramesetterCreateFrame(setter, CFRange(), path, nil), context)
            return
        }
        let line = CTLineCreateWithAttributedString(text)
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
        if cell.rotation != 0 {
            context.translateBy(x: frame.width / 2, y: frame.height / 2)
            context.rotate(by: CGFloat(cell.rotation) * .pi / 180)
            context.textPosition = CGPoint(x: -width / 2, y: -(ascent - descent) / 2)
            CTLineDraw(line, context)
            return
        }
        let x: CGFloat = switch cell.horizontal {
        case .left, .fill, .justify: inset + cell.indent
        case .center: (frame.width - width) / 2
        case .right: frame.width - inset - cell.indent - width
        }
        let y: CGFloat = switch cell.vertical {
        case .top: frame.height - inset - ascent
        case .center: (frame.height - ascent - descent) / 2 + descent
        case .bottom: descent + inset
        }
        context.textPosition = CGPoint(x: x, y: y)
        CTLineDraw(line, context)
        // CoreText has no strikethrough: drawn through each struck run.
        var start = x
        for run in cell.runs {
            let runWidth = measure.width(run.text, run.font) * cell.scale
            if run.font.strike {
                let font = measure.ctFont(run.font, scale: cell.scale)
                let through = y + CTFontGetXHeight(font) / 2
                context.setStrokeColor(cgColor(run.font.color))
                context.setLineWidth(max(0.5, CTFontGetUnderlineThickness(font)))
                context.strokeLineSegments(between: [CGPoint(x: start, y: through), CGPoint(x: start + runWidth, y: through)])
            }
            start += runWidth
        }
    }

    private func drawHeadings(in context: CGContext, measure: inout Measure) {
        let band = headings
        context.setFillColor(cgColor(Self.headingFill))
        context.fill(CGRect(x: 0, y: 0, width: size.width, height: band.height))
        context.fill(CGRect(x: 0, y: 0, width: band.width, height: size.height))
        var lines: [Line] = []
        func line(_ a: CGPoint, _ b: CGPoint) {
            lines.append(Line(from: a, to: b, style: "thin", color: Self.headingLine, width: 0.75))
        }
        var labels: [Cell] = []
        var label = font
        label.color = Self.headingText
        label.bold = false; label.italic = false; label.underline = .none; label.strike = false
        for column in columns where column.size > 0 {
            let box = CGRect(x: column.start, y: 0, width: column.size, height: band.height)
            line(CGPoint(x: box.maxX, y: 0), CGPoint(x: box.maxX, y: band.height))
            labels.append(Self.label(XlsCellReference.columnName(column.index), box, label))
        }
        for row in rows where row.size > 0 {
            let box = CGRect(x: 0, y: row.start, width: band.width, height: row.size)
            line(CGPoint(x: 0, y: box.maxY), CGPoint(x: band.width, y: box.maxY))
            labels.append(Self.label(String(row.index + 1), box, label))
        }
        line(CGPoint(x: 0, y: band.height), CGPoint(x: size.width, y: band.height))
        line(CGPoint(x: band.width, y: 0), CGPoint(x: band.width, y: size.height))
        stroke(lines, in: context)
        for cell in labels { drawText(of: cell, in: context, measure: &measure) }
    }

    static func label(_ text: String, _ box: CGRect, _ font: Font) -> Cell {
        Cell(reference: XlsCellReference(row: 0, column: 0), frame: box, textFrame: box, runs: [Run(text: text, font: font)],
             horizontal: .center, vertical: .center, wraps: false, indent: 0, rotation: 0, stacked: false, scale: 1,
             fill: nil, hasComment: false)
    }

    /// The dashes of a border style, in points.
    static func dashes(_ style: String) -> [CGFloat] {
        switch style {
        case "hair": [0.75, 0.75]
        case "dotted": [0.75, 1.5]
        case "dashed": [2.25, 1.5]
        case "mediumDashed": [6, 3]
        case "dashDot": [6, 1.5, 1.5, 1.5]
        case "mediumDashDot", "slantDashDot": [6, 3, 3, 3]
        case "dashDotDot": [6, 1.5, 1.5, 1.5, 1.5, 1.5]
        case "mediumDashDotDot": [6, 3, 3, 3, 3, 3]
        default: []
        }
    }

    private func stroke(_ lines: [Line], in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        context.setLineCap(.butt)
        for line in lines {
            context.setStrokeColor(cgColor(line.color))
            context.setLineDash(phase: 0, lengths: Self.dashes(line.style))
            if line.style == "double" {
                // Two thin lines with a gap: across the edge, a point either side of it.
                let vertical = line.from.x == line.to.x
                let offset: CGFloat = 0.75
                context.setLineWidth(0.75)
                for side in [-offset, offset] {
                    let dx = vertical ? side : 0, dy = vertical ? 0 : side
                    context.strokeLineSegments(between: [CGPoint(x: line.from.x + dx, y: line.from.y + dy),
                                                         CGPoint(x: line.to.x + dx, y: line.to.y + dy)])
                }
            } else {
                context.setLineWidth(line.width)
                context.strokeLineSegments(between: [line.from, line.to])
            }
        }
    }

    // MARK: HTML

    /// The layout as HTML: each cell placed where it's drawn, its text as text (it can be selected and copied), and
    /// fills, gridlines and borders in SVG. A whole page, or only the sheet's `<div>` to put in one.
    public func html(page: Bool = true) -> String {
        func pt(_ value: CGFloat) -> String {
            let rounded = (value * 100).rounded() / 100
            return rounded == rounded.rounded() ? String(Int(rounded)) : String(describing: rounded)
        }
        func hex(_ rgb: UInt32) -> String { "#" + String(format: "%06X", rgb & 0xFF_FFFF) }
        func svgLines(_ lines: [Line]) -> String {
            lines.map { line in
                let dash = Self.dashes(line.style).map(pt).joined(separator: " ")
                if line.style == "double" {
                    let vertical = line.from.x == line.to.x
                    return [-0.75, 0.75].map { (side: CGFloat) -> String in
                        let dx = vertical ? side : 0, dy = vertical ? 0 : side
                        return "<line x1=\"\(pt(line.from.x + dx))\" y1=\"\(pt(line.from.y + dy))\" x2=\"\(pt(line.to.x + dx))\" y2=\"\(pt(line.to.y + dy))\" stroke=\"\(hex(line.color))\" stroke-width=\"0.75\"/>"
                    }.joined()
                }
                return "<line x1=\"\(pt(line.from.x))\" y1=\"\(pt(line.from.y))\" x2=\"\(pt(line.to.x))\" y2=\"\(pt(line.to.y))\" stroke=\"\(hex(line.color))\" stroke-width=\"\(pt(line.width))\"\(dash.isEmpty ? "" : " stroke-dasharray=\"\(dash)\"")/>"
            }.joined(separator: "\n")
        }
        func css(_ font: Font, scale: CGFloat = 1) -> String {
            var out = "font-family:\(Self.cssFamily(font.name));font-size:\(pt(CGFloat(font.size) * scale))pt;color:\(hex(font.color))"
            if font.bold { out += ";font-weight:bold" }
            if font.italic { out += ";font-style:italic" }
            var decoration: [String] = []
            if font.underline != .none { decoration.append("underline") }
            if font.strike { decoration.append("line-through") }
            if !decoration.isEmpty { out += ";text-decoration:\(decoration.joined(separator: " "))" }
            if font.underline == .double { out += ";text-decoration-style:double" }
            if font.script == .superscript { out += ";vertical-align:super;font-size:\(pt(CGFloat(font.size) * scale * 0.66))pt" }
            if font.script == .subscript { out += ";vertical-align:sub;font-size:\(pt(CGFloat(font.size) * scale * 0.66))pt" }
            return out
        }
        func textDiv(_ cell: Cell) -> String {
            // The browser's fonts aren't the ones measured: spilled text may take all the room Excel would give it.
            let box = cell.room ?? cell.textFrame
            let justify = switch cell.horizontal {
            case .left, .fill, .justify: "flex-start"
            case .center: "center"
            case .right: "flex-end"
            }
            let align = switch cell.vertical { case .top: "flex-start"; case .center: "center"; case .bottom: "flex-end" }
            let textAlign = switch cell.horizontal {
            case .left, .fill: "left"; case .center: "center"; case .right: "right"; case .justify: "justify"
            }
            var padding = "0 \(pt(Self.textInset))pt"
            if cell.indent > 0 {
                padding = cell.horizontal == .right ? "0 \(pt(Self.textInset + cell.indent))pt 0 \(pt(Self.textInset))pt"
                    : "0 \(pt(Self.textInset))pt 0 \(pt(Self.textInset + cell.indent))pt"
            }
            // Centred text that spills is centred on its own cell, not on the room it spills over.
            var shift = ""
            if cell.horizontal == .center, box != cell.frame {
                let offset = cell.frame.midX - box.midX
                if offset != 0 { shift = ";position:relative;left:\(pt(offset))pt" }
            }
            let rotate = cell.rotation != 0 ? ";transform:rotate(\(-cell.rotation)deg);white-space:nowrap" : ""
            var spans = cell.runs.map { "<span style=\"\(css($0.font, scale: cell.scale))\">\(Self.escape($0.text))</span>" }.joined()
            var inner = cell.wraps ? "width:100%" : ""
            if let at = cell.fillAt, cell.runs.count == 1 {
                // A format's fill takes whatever room the browser's font leaves.
                let text = Array(cell.runs[0].text), style = css(cell.runs[0].font, scale: cell.scale)
                let before = String(text[..<min(at.offset, text.count)])
                let filler = String(text[min(at.offset, text.count)..<min(at.offset + at.count, text.count)])
                let after = String(text[min(at.offset + at.count, text.count)...])
                let repeated = String(repeating: filler.first.map(String.init) ?? " ", count: 400)
                spans = "<span style=\"\(style)\">\(Self.escape(before))</span>"
                    + "<span style=\"\(style);flex:1 1 0;overflow:hidden\">\(Self.escape(repeated))</span>"
                    + "<span style=\"\(style)\">\(Self.escape(after))</span>"
                inner = "width:100%;display:flex"
            }
            return "<div style=\"position:absolute;left:\(pt(box.minX))pt;top:\(pt(box.minY))pt;width:\(pt(box.width))pt;height:\(pt(box.height))pt;"
                + "box-sizing:border-box;padding:\(padding);overflow:hidden;display:flex;justify-content:\(justify);align-items:\(align);"
                + "white-space:\(cell.wraps ? "pre-wrap" : "pre");text-align:\(textAlign);line-height:1.2\">"
                + "<div style=\"\(inner)\(shift)\(rotate)\">\(spans)</div></div>"
        }

        let w = pt(size.width), h = pt(size.height)
        var out = ""
        out += "<div class=\"xlskit-sheet\" style=\"position:relative;width:\(w)pt;height:\(h)pt;background:#FFFFFF;\(css(font))\">\n"
        out += "<svg style=\"position:absolute;left:0;top:0\" width=\"\(w)pt\" height=\"\(h)pt\" viewBox=\"0 0 \(w) \(h)\">\n"
        for cell in cells {
            guard let fill = cell.fill else { continue }
            out += "<rect x=\"\(pt(cell.frame.minX))\" y=\"\(pt(cell.frame.minY))\" width=\"\(pt(cell.frame.width))\" height=\"\(pt(cell.frame.height))\" fill=\"\(hex(fill))\"/>\n"
        }
        out += svgLines(gridLines) + "\n"
        var labels: [Cell] = []
        if headings != .zero {
            out += "<rect x=\"0\" y=\"0\" width=\"\(w)\" height=\"\(pt(headings.height))\" fill=\"\(hex(Self.headingFill))\"/>\n"
            out += "<rect x=\"0\" y=\"0\" width=\"\(pt(headings.width))\" height=\"\(h)\" fill=\"\(hex(Self.headingFill))\"/>\n"
            var lines: [Line] = []
            var label = font
            label.color = Self.headingText
            label.bold = false; label.italic = false; label.underline = .none; label.strike = false
            for column in columns where column.size > 0 {
                let box = CGRect(x: column.start, y: 0, width: column.size, height: headings.height)
                lines.append(Line(from: CGPoint(x: box.maxX, y: 0), to: CGPoint(x: box.maxX, y: box.maxY), style: "thin", color: Self.headingLine, width: 0.75))
                labels.append(Self.label(XlsCellReference.columnName(column.index), box, label))
            }
            for row in rows where row.size > 0 {
                let box = CGRect(x: 0, y: row.start, width: headings.width, height: row.size)
                lines.append(Line(from: CGPoint(x: 0, y: box.maxY), to: CGPoint(x: box.maxX, y: box.maxY), style: "thin", color: Self.headingLine, width: 0.75))
                labels.append(Self.label(String(row.index + 1), box, label))
            }
            lines.append(Line(from: CGPoint(x: 0, y: headings.height), to: CGPoint(x: size.width, y: headings.height), style: "thin", color: Self.headingLine, width: 0.75))
            lines.append(Line(from: CGPoint(x: headings.width, y: 0), to: CGPoint(x: headings.width, y: size.height), style: "thin", color: Self.headingLine, width: 0.75))
            out += svgLines(lines) + "\n"
        }
        out += "</svg>\n"
        for cell in labels + cells where !cell.runs.isEmpty { out += textDiv(cell) + "\n" }
        out += "<svg style=\"position:absolute;left:0;top:0;pointer-events:none\" width=\"\(w)pt\" height=\"\(h)pt\" viewBox=\"0 0 \(w) \(h)\">\n"
        out += svgLines(borders) + "\n"
        for cell in cells where cell.hasComment {
            let f = cell.frame, corner = min(4.5, f.width / 2, f.height / 2)
            out += "<polygon points=\"\(pt(f.maxX - corner)),\(pt(f.minY)) \(pt(f.maxX)),\(pt(f.minY)) \(pt(f.maxX)),\(pt(f.minY + corner))\" fill=\"#FF0000\"/>\n"
        }
        out += "</svg>\n</div>"
        guard page else { return out }
        return "<!DOCTYPE html>\n<html><head><meta charset=\"utf-8\"><title>\(Self.escape(range.description))</title></head>\n<body style=\"margin:0\">\n\(out)\n</body></html>\n"
    }

    static func escape(_ text: String) -> String {
        var out = ""
        for c in text {
            switch c {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            default: out.append(c)
            }
        }
        return out
    }

    /// A font's name for CSS, quoted, with something like it after it.
    static func cssFamily(_ name: String) -> String {
        let clean = name.filter { $0 != "'" && $0 != "\"" && $0 != ";" && $0 != "<" && $0 != ">" && $0 != "\\" }
        // Carlito and Caladea are made to Calibri's and Cambria's measure, for computers without Office.
        let alike = ["calibri": ",'Carlito'", "cambria": ",'Caladea'", "arial": ",'Liberation Sans'"][clean.lowercased()] ?? ""
        return "'\(clean)'\(alike),sans-serif"
    }
}

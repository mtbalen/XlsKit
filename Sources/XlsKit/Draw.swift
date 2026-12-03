import Foundation
import CoreGraphics
import CoreText
import ImageIO

extension XlsLayout {
    // MARK: Drawing

    /// Draws the layout at the context's origin, a point to a unit: fills, gridlines, text, borders, the red corner of
    /// a comment, and the headings if laid out with them. The background is left as it is. `flipped` says the
    /// context's y runs downwards (UIKit's, a flipped NSView's); a bitmap's or PDF's runs upwards. `rect`, in the
    /// layout's own points (y down from its top), draws only what reaches into it: a view showing part of a large sheet
    /// draws that part, not every cell.
    public func draw(in context: CGContext, flipped: Bool = false, rect: CGRect? = nil) {
        context.saveGState()
        defer { context.restoreGState() }
        if !flipped {
            context.translateBy(x: 0, y: size.height)
            context.scaleBy(x: 1, y: -1)
        }
        // Lines reach a couple of points either side of their edge (a thick border, a double one).
        let area = rect?.insetBy(dx: -4, dy: -4)
        func shows(_ cell: Cell) -> Bool { area.map { cell.frame.union(cell.textFrame).intersects($0) } ?? true }
        func shown(_ lines: [Line]) -> [Line] {
            guard let area else { return lines }
            return lines.filter { CGRect(x: min($0.from.x, $0.to.x), y: min($0.from.y, $0.to.y),
                                         width: abs($0.to.x - $0.from.x), height: abs($0.to.y - $0.from.y)).intersects(area) }
        }
        if let rect { context.clip(to: rect) }
        var measure = Measure()
        measure.rounded = excel == .mac
        for cell in cells where cell.fill != nil && shows(cell) {
            context.setFillColor(cgColor(cell.fill!))
            context.fill(cell.frame)
        }
        stroke(shown(gridLines), grid: true, in: context)
        if headings != .zero { drawHeadings(in: context, measure: &measure, area: area) }
        for cell in cells where !cell.runs.isEmpty && shows(cell) {
            drawText(of: cell, in: context, measure: &measure)
        }
        stroke(shown(borders), in: context)
        context.setFillColor(cgColor(0xFF0000))
        for cell in cells where cell.hasComment && shows(cell) {
            let corner = min(4.5, cell.frame.width / 2, cell.frame.height / 2)
            context.beginPath()
            context.move(to: CGPoint(x: cell.frame.maxX - corner, y: cell.frame.minY))
            context.addLine(to: CGPoint(x: cell.frame.maxX, y: cell.frame.minY))
            context.addLine(to: CGPoint(x: cell.frame.maxX, y: cell.frame.minY + corner))
            context.closePath()
            context.fillPath()
        }
    }

    /// The layout as a one-page PDF, a point to a point: its text kept as text, so it can be found and copied.
    public func pdf() -> Data? {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: size)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &box, nil) else { return nil }
        context.beginPDFPage(nil)
        draw(in: context)
        context.endPDFPage()
        context.closePDF()
        return data as Data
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

    /// Room between a cell's edge and its text, for fitting it: Excel's three pixels.
    static let textInset: CGFloat = 2.25
    /// Where Excel for the Mac sets text from a cell's right edge, in points.
    static let rightInset: CGFloat = 3
    /// And from its left: a quarter of its font's digit, rounded up, the digit rounded to a point.
    static func leftInset(_ cell: Cell, measure: inout Measure) -> CGFloat {
        guard let font = cell.runs.first?.font else { return 2 }
        return leftInset(font, scale: cell.scale, measure: &measure)
    }

    static func leftInset(_ font: Font, scale: CGFloat = 1, measure: inout Measure) -> CGFloat {
        var font = font
        font.size *= Double(scale)
        return (measure.width("0", font).rounded() / 4).rounded(.up)
    }

    private func drawText(of cell: Cell, in context: CGContext, measure: inout Measure) {
        context.saveGState()
        defer { context.restoreGState() }
        // Inside the gridline on its right, as Excel clips it.
        context.clip(to: CGRect(x: cell.textFrame.minX, y: cell.textFrame.minY,
                                width: max(0, cell.textFrame.width - 1), height: cell.textFrame.height))
        // Glyphs draw upwards: work in the frame's own space, its origin at the bottom left.
        let frame = cell.frame
        context.translateBy(x: frame.minX, y: frame.maxY)
        context.scaleBy(x: 1, y: -1)
        let inset = Self.textInset
        let rounded = measure.rounded
        var text = SetText(cell.runs, scale: cell.scale, rounded: rounded, paddings: cell.paddings, measure: &measure)
        if cell.rotation != 0 {
            // Turned text, set as Excel for the Mac sets it: its box (the line, its ascent and descent rounded to whole
            // points) turned, and the box's corner where the line starts at its ascent placed on a whole point. The
            // turned box's extents are rounded as Excel rounds them, and its insets grow with the turn: by the left
            // inset (rounded, times the sine) at the bottom and across.
            let all = 0..<text.glyphs.count
            let angle = CGFloat(cell.rotation) * .pi / 180
            let (c, s) = (abs(cos(angle)), abs(sin(angle)))
            func whole(_ v: CGFloat) -> CGFloat { (v + 0.5 + 1e-9).rounded(.down) }
            let ascent = text.ascent.rounded(), height = ascent + text.descent.rounded()
            let width = text.width
            let rising = cell.rotation > 0
            let leftInset = Self.leftInset(cell, measure: &measure)
            let across = whole(leftInset * s + width * c + height * s)   // the turned box's width
            let w = frame.width, h = frame.height
            let left: CGFloat = switch cell.horizontal {
            case .center: leftInset + ((w - leftInset - Self.rightInset - across) / 2).rounded(.down)
            case .right: w - Self.rightInset - cell.indent - across
            default: leftInset + cell.indent
            }
            // The corner, measured down from the frame's top.
            let cornerX = left + (rising ? 0 : whole(height * s))
            let rise = rising ? whole(width * s) : 0               // the corner below the box's top
            let cornerY: CGFloat = switch cell.vertical {
            case .top: leftInset + rise
            case .center, .distributed: ((h - width * s - height * c) / 2).rounded(.down) + rise
            case .bottom, .justify: h - 1 - whole(leftInset * s) - whole(height * c) - (rising ? 0 : whole(width * s))
            }
            // The line's start: down the ascent from the corner, turned. This context's y runs upwards.
            let x = cornerX + ascent * sin(angle)
            let y = (h - cornerY) - ascent * cos(angle)
            context.translateBy(x: x, y: y)
            context.rotate(by: angle)
            text.draw(all, at: .zero, in: context)
            return
        }
        // Wrapped within the insets: wider than the room Excel fits the row's height to, so a row can have a line
        // more than it shows, as in Excel.
        let leftInset = Self.leftInset(cell, measure: &measure)
        let room = frame.width - leftInset - Self.rightInset - cell.indent
        // A format's fill reaches the right inset: what follows it sits there, as in Excel.
        if let fill = cell.fillAt, fill.count > 0, !cell.wraps, let last = text.glyphs.lastIndex(where: { $0.index == fill.offset + fill.count - 1 }) {
            let spare = room - text.width
            if spare > 0 { text.glyphs[last].advance += spare }
        }
        let lines = cell.wraps ? text.lines(width: max(1, room)) : [0..<text.glyphs.count]
        // Lines as Excel for the Mac sets them: each as high as its row would fit one (the point more a row of
        // several lines has isn't between them), its baseline the descent, rounded, and a point above its bottom.
        let pitch = (cell.runs.map { Self.lineHeight($0.font, measure: &measure) }.max() ?? 0) * cell.scale
        let lift = cell.vertical == .bottom ? max(cell.lift, text.descent.rounded() + 1) : text.descent.rounded() + 1
        let block = CGFloat(lines.count) * pitch
        // The bottom of the lines, measured up from the frame's bottom.
        // Centred as Excel for the Mac centres: one line a point above the middle, rounded up; several, rounded down.
        let centred = lines.count == 1 ? ((frame.height - block + 1) / 2).rounded(.up) : ((frame.height - block) / 2).rounded(.down)
        var spread: CGFloat = 0
        let bottom: CGFloat = switch cell.vertical {
        case .top: frame.height - block
        case .center: centred
        case .bottom: 0
        case .justify, .distributed:
            if lines.count == 1 { cell.vertical == .justify ? frame.height - block : centred }
            else if block >= frame.height { frame.height - block }
            else {
                // The lines spread over the height, the first at the top and the last at the bottom.
                { spread = (frame.height - block) / CGFloat(lines.count - 1); return 0 }()
            }
        }
        for (n, line) in lines.enumerated() {
            let width = text.trimmedWidth(line)
            let x: CGFloat = switch cell.horizontal {
            case .left, .fill, .justify: leftInset + cell.indent
            case .center: cell.hashes ? ((frame.width - width) / 2).rounded(.down)
                : ((frame.width + leftInset - Self.rightInset - width) / 2).rounded(cell.stacked ? .down : .toNearestOrAwayFromZero)
            case .right:
                // Too wide for its room (a digit in a column narrower than one), it's centred, as in Excel for the Mac,
                // but its end no further right than the cell's.
                cell.number && width > room && !cell.wraps && !cell.hashes
                    ? min(((frame.width + leftInset - Self.rightInset - width) / 2 + 0.5).rounded(.down), frame.width - width)
                    : frame.width - Self.rightInset - cell.indent - width
            }
            // Stacked letters sit two points higher, as Excel for the Mac draws them.
            let baseline = bottom + CGFloat(lines.count - 1 - n) * (pitch + spread) + lift + (cell.stacked ? 2 : 0)
            // Justified, every line but the last reaches across: its spaces share the room it leaves, a point at a
            // time, the first spaces taking any over.
            var spaces: [Int: CGFloat] = [:]
            if cell.horizontal == .justify, n < lines.count - 1 {
                var end = line.upperBound
                while end > line.lowerBound, text.glyphs[end - 1].character == " " { end -= 1 }
                let gaps = (line.lowerBound..<end).filter { text.glyphs[$0].character == " " }
                let extra = (room - width).rounded(.down)
                if !gaps.isEmpty, extra > 0 {
                    let each = (extra / CGFloat(gaps.count)).rounded(.down)
                    let over = Int(extra) - Int(each) * gaps.count
                    for (k, gap) in gaps.enumerated() { spaces[gap] = each + (k < over ? 1 : 0) }
                }
            }
            text.draw(line, at: CGPoint(x: x, y: baseline), extra: spaces, in: context)
        }
    }

    private func drawHeadings(in context: CGContext, measure: inout Measure, area: CGRect? = nil) {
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
        if let area {
            lines = lines.filter { CGRect(x: min($0.from.x, $0.to.x), y: min($0.from.y, $0.to.y),
                                          width: abs($0.to.x - $0.from.x), height: abs($0.to.y - $0.from.y)).intersects(area) }
        }
        stroke(lines, in: context)
        for cell in labels where area.map(cell.frame.intersects) ?? true { drawText(of: cell, in: context, measure: &measure) }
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

    private func stroke(_ lines: [Line], grid: Bool = false, in context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        context.setLineCap(.butt)
        for line in lines {
            context.setStrokeColor(cgColor(line.color))
            let vertical = line.from.x == line.to.x, horizontal = line.from.y == line.to.y
            if excel == .mac, vertical || horizontal {
                strokeAsMac(line, vertical: vertical, grid: grid, in: context)
                continue
            }
            context.setLineDash(phase: 0, lengths: Self.dashes(line.style))
            if line.style == "double" {
                // Two thin lines with a gap: across the edge, a point either side of it.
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

    /// Where Excel for the Mac puts a line across its edge, in whole points before (and after) it: thin lines in the
    /// point before the edge, medium in the two before, thick in two before and one after, double in the point
    /// before and the one after the next.
    static func macBands(_ style: String) -> [(from: CGFloat, to: CGFloat)] {
        switch style {
        case "medium", "mediumDashed", "mediumDashDot", "mediumDashDotDot": [(-2, 0)]
        case "thick", "slantDashDot": [(-2, 1)]
        case "double": [(-1, 0), (1, 2)]
        default: [(-1, 0)]
        }
    }

    /// Excel for the Mac's dashes, in points, from its pictures: the patterns run from a point before the sheet's
    /// edge, so a line's dashes fall where they would there.
    static func macDashes(_ style: String) -> [CGFloat] {
        switch style {
        case "hair": [1, 1]
        case "dotted": [2, 2]
        case "dashed": [3, 1]
        case "mediumDashed": [9, 3]
        case "dashDot", "mediumDashDot": [9, 3, 3, 3]
        case "dashDotDot", "mediumDashDotDot": [9, 3, 3, 3, 3, 3]
        case "slantDashDot": [11, 1, 5, 1]
        default: []
        }
    }

    private func strokeAsMac(_ line: Line, vertical: Bool, grid: Bool, in context: CGContext) {
        // Along the line: from a point before its start, so corners meet; a gridline down a column from its start, as
        // the one across the row above takes the corner (and a fill above hides it).
        let start = vertical ? min(line.from.y, line.to.y) : min(line.from.x, line.to.x)
        let end = vertical ? max(line.from.y, line.to.y) : max(line.from.x, line.to.x)
        let edge = vertical ? line.from.x : line.from.y
        if line.style == "slantDashDot" {
            // Excel for the Mac's slanted dash-dot: each dash a parallelogram between the edge and two points in, its
            // inner side half a point in and its outer side a point further and two points on along the line, filled
            // and outlined a point wide. A 9-point dash and a 3-point one, 3 points apart, every 18 points from the
            // sheet's corner.
            let low = start - 1.5, high = end - 0.5
            let inner = edge - 0.5, outer = edge - 1.5
            func point(_ along: CGFloat, _ across: CGFloat) -> CGPoint {
                vertical ? CGPoint(x: across, y: along) : CGPoint(x: along, y: across)
            }
            context.saveGState()
            let band = vertical ? CGRect(x: edge - 3, y: low - 0.5, width: 4, height: high - low + 1)
                : CGRect(x: low - 0.5, y: edge - 3, width: high - low + 1, height: 4)
            context.clip(to: band)
            context.setFillColor(cgColor(line.color))
            context.setLineWidth(1)
            context.setLineDash(phase: 0, lengths: [])
            var k = ((low - 12) / 18).rounded(.down)
            while 18 * k - 0.5 <= high {
                for (at, length) in [(18 * k - 0.5, CGFloat(9)), (18 * k + 11.5, CGFloat(3))] where at >= low - 0.01 && at <= high {
                    let path = CGMutablePath()
                    path.addLines(between: [point(at, inner), point(at + length, inner),
                                            point(at + length + 2, outer), point(at + 2, outer)])
                    path.closeSubpath()
                    context.addPath(path)
                    context.drawPath(using: .fillStroke)
                }
                k += 1
            }
            context.restoreGState()
            return
        }
        let dashes = Self.macDashes(line.style)
        let period = dashes.reduce(0, +)
        context.setLineDash(phase: period > 0 ? start.truncatingRemainder(dividingBy: period) : 0, lengths: dashes)
        for band in Self.macBands(line.style) {
            let middle = edge + (band.from + band.to) / 2
            context.setLineWidth(band.to - band.from)
            let back: CGFloat = grid && vertical ? 0 : 1
            let a = vertical ? CGPoint(x: middle, y: start - back) : CGPoint(x: start - back, y: middle)
            let b = vertical ? CGPoint(x: middle, y: end) : CGPoint(x: end, y: middle)
            context.strokeLineSegments(between: [a, b])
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
            if font.underline == .double || font.underline == .doubleAccounting { out += ";text-decoration-style:double" }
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
            let align = switch cell.vertical {
            case .top: "flex-start"; case .center: "center"; case .bottom: "flex-end"; case .justify, .distributed: "space-between"
            }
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
            // A format's padding: its character, hidden, so the space is as wide as it.
            func escaped(_ text: String, from base: Int) -> String {
                guard !cell.paddings.isEmpty else { return Self.escape(text) }
                var out = ""
                for (n, character) in text.enumerated() {
                    if let wide = cell.paddings[base + n] {
                        out += "<span style=\"visibility:hidden\">\(Self.escape(String(wide)))</span>"
                    } else { out += Self.escape(String(character)) }
                }
                return out
            }
            var base = 0
            var spans = cell.runs.map { run -> String in
                defer { base += run.text.count }
                return "<span style=\"\(css(run.font, scale: cell.scale))\">\(escaped(run.text, from: base))</span>"
            }.joined()
            var inner = cell.wraps ? "width:100%" : ""
            if let at = cell.fillAt, cell.runs.count == 1 {
                // A format's fill takes whatever room the browser's font leaves.
                let text = Array(cell.runs[0].text), style = css(cell.runs[0].font, scale: cell.scale)
                let before = String(text[..<min(at.offset, text.count)])
                let filler = String(text[min(at.offset, text.count)..<min(at.offset + at.count, text.count)])
                let after = String(text[min(at.offset + at.count, text.count)...])
                let repeated = String(repeating: filler.first.map(String.init) ?? " ", count: 400)
                spans = "<span style=\"\(style)\">\(escaped(before, from: 0))</span>"
                    + "<span style=\"\(style);flex:1 1 0;overflow:hidden\">\(Self.escape(repeated))</span>"
                    + "<span style=\"\(style)\">\(escaped(after, from: at.offset + at.count))</span>"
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

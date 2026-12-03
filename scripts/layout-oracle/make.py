#!/usr/bin/env python3
"""Writes the layout oracle's workbooks, and the AppleScript that has Excel answer for them.

    python3 make.py OUT [NAMES]   (only the workbooks named, Calibri, Faces, …; all by default)

Each workbook has a Normal font of its own (column widths are counted in its digits), and sheets that each try one
thing: widths, heights, alignment, text spilling, fonts, fills, borders, merges, formats. OUT/cases.json says which
block of each sheet to ask about. OUT/<workbook>.applescript has Excel, with that workbook open, give each column's and row's
size and place, each cell's text as it shows it, and a picture of the block (as a PDF), and close it unsaved.

Written by hand, not by a library, so each sheet holds exactly what it says.
"""
import json, os, sys, zipfile
from xml.sax.saxutils import escape, quoteattr

MAIN = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
REL = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"


def column(n):
    s, n = "", n + 1
    while n:
        n, r = divmod(n - 1, 26)
        s = chr(65 + r) + s
    return s


def ref(r, c):
    return f"{column(c)}{r + 1}"


class Book:
    def __init__(self, name, font, size):
        self.name = name
        self.normal_name = font
        self.fonts = [f'<font><sz val="{size}"/><name val="{font}"/></font>']
        self.fills = ['<fill><patternFill patternType="none"/></fill>', '<fill><patternFill patternType="gray125"/></fill>']
        self.borders = ['<border><left/><right/><top/><bottom/><diagonal/></border>']
        self.numfmts = {}
        self.xfs = ['<xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>']
        self.sheets = []

    def _index(self, items, xml):
        if xml not in items:
            items.append(xml)
        return items.index(xml)

    def style(self, font=None, fill=None, border=None, fmt=None, align=None):
        """A cell format: font/fill/border as their XML's inside, a number format code, alignment attributes."""
        f = self._index(self.fonts, f"<font>{font}</font>") if font else 0
        fi = self._index(self.fills, f"<fill>{fill}</fill>") if fill else 0
        b = self._index(self.borders, f"<border{border}") if border else 0
        n = 0
        if isinstance(fmt, int):
            n = fmt
        elif fmt:
            n = self.numfmts.setdefault(fmt, 164 + len(self.numfmts))
        a = "".join(f' {k}={quoteattr(str(v))}' for k, v in (align or {}).items())
        xf = (f'<xf numFmtId="{n}" fontId="{f}" fillId="{fi}" borderId="{b}" xfId="0" applyNumberFormat="1" applyFont="1" '
              f'applyFill="1" applyBorder="1" applyAlignment="1">' + (f"<alignment{a}/>" if a else "") + "</xf>")
        return self._index(self.xfs, xf)

    def sheet(self, name, last, **kw):
        s = Sheet(name, last, **kw)
        self.sheets.append(s)
        return s

    def write(self, out):
        n = len(self.sheets)
        numfmts = "".join(f'<numFmt numFmtId="{i}" formatCode={quoteattr(c)}/>' for c, i in self.numfmts.items())
        styles = (f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<styleSheet xmlns="{MAIN}">'
                  + (f'<numFmts count="{len(self.numfmts)}">{numfmts}</numFmts>' if numfmts else "")
                  + f'<fonts count="{len(self.fonts)}">{"".join(self.fonts)}</fonts>'
                  + f'<fills count="{len(self.fills)}">{"".join(self.fills)}</fills>'
                  + f'<borders count="{len(self.borders)}">{"".join(self.borders)}</borders>'
                  + '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
                  + f'<cellXfs count="{len(self.xfs)}">{"".join(self.xfs)}</cellXfs>'
                  + '<cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>')
        types = ('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
                 '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
                 '<Default Extension="xml" ContentType="application/xml"/>'
                 '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
                 '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'
                 + "".join(f'<Override PartName="/xl/worksheets/sheet{i + 1}.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
                           for i in range(n)) + "</Types>")
        workbook = (f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<workbook xmlns="{MAIN}" xmlns:r="{REL}"><sheets>'
                    + "".join(f'<sheet name="{s.name}" sheetId="{i + 1}" r:id="rId{i + 1}"/>' for i, s in enumerate(self.sheets))
                    + "</sheets></workbook>")
        rels = ('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
                + "".join(f'<Relationship Id="rId{i + 1}" Type="{REL}/worksheet" Target="worksheets/sheet{i + 1}.xml"/>' for i in range(n))
                + f'<Relationship Id="rIdS" Type="{REL}/styles" Target="styles.xml"/></Relationships>')
        with zipfile.ZipFile(os.path.join(out, self.name + ".xlsx"), "w", zipfile.ZIP_DEFLATED) as z:
            z.writestr("[Content_Types].xml", types)
            z.writestr("_rels/.rels", '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
                       f'<Relationship Id="rId1" Type="{REL}/officeDocument" Target="xl/workbook.xml"/></Relationships>')
            z.writestr("xl/workbook.xml", workbook)
            z.writestr("xl/_rels/workbook.xml.rels", rels)
            z.writestr("xl/styles.xml", styles)
            for i, s in enumerate(self.sheets):
                z.writestr(f"xl/worksheets/sheet{i + 1}.xml", s.xml())


class Sheet:
    def __init__(self, name, last, format_pr=None, grid=True):
        self.name, self.last = name, last           # last: the block's last cell, "F20"
        self.format_pr = format_pr
        self.grid = grid
        self.cols, self.rows, self.merges = [], {}, []

    def col(self, first, last=None, width=None, hidden=False):
        a = f' width="{width}" customWidth="1"' if width is not None else ""
        self.cols.append(f'<col min="{first}" max="{last or first}"{a}{" hidden=\"1\"" if hidden else ""}/>')

    def row(self, r, height=None, custom=True, hidden=False):
        attrs = ""
        if height is not None:
            attrs += f' ht="{height}"' + (' customHeight="1"' if custom else "")
        if hidden:
            attrs += ' hidden="1"'
        self.rows.setdefault(r, [attrs, []])[0] = attrs

    def cell(self, r, c, value=None, style=0, rich=None):
        """Row and column from 0. value: str, number, bool; rich: [(text, font XML inside <rPr>)]."""
        a = f' s="{style}"' if style else ""
        if rich is not None:
            runs = "".join(f'<r>{f"<rPr>{f}</rPr>" if f else ""}<t xml:space="preserve">{escape(t)}</t></r>' for t, f in rich)
            xml = f'<c r="{ref(r, c)}"{a} t="inlineStr"><is>{runs}</is></c>'
        elif value is None:
            xml = f'<c r="{ref(r, c)}"{a}/>'
        elif isinstance(value, bool):
            xml = f'<c r="{ref(r, c)}"{a} t="b"><v>{int(value)}</v></c>'
        elif isinstance(value, str):
            xml = f'<c r="{ref(r, c)}"{a} t="inlineStr"><is><t xml:space="preserve">{escape(value)}</t></is></c>'
        else:
            xml = f'<c r="{ref(r, c)}"{a}><v>{repr(float(value))}</v></c>'
        self.rows.setdefault(r, ["", []])[1].append((c, xml))

    def merge(self, area):
        self.merges.append(area)

    def xml(self):
        view = '<sheetViews><sheetView workbookViewId="0"' + ("" if self.grid else ' showGridLines="0"') + "/></sheetViews>"
        pr = f"<sheetFormatPr {self.format_pr}/>" if self.format_pr else ""
        cols = f"<cols>{''.join(self.cols)}</cols>" if self.cols else ""
        data = "".join(f'<row r="{r + 1}"{attrs}>' + "".join(x for _, x in sorted(cells)) + "</row>"
                       for r, (attrs, cells) in sorted(self.rows.items()))
        merges = f'<mergeCells count="{len(self.merges)}">' + "".join(f'<mergeCell ref="{m}"/>' for m in self.merges) + "</mergeCells>" if self.merges else ""
        return (f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<worksheet xmlns="{MAIN}">{view}{pr}{cols}'
                f"<sheetData>{data}</sheetData>{merges}</worksheet>")


LONG = "The quick brown fox jumps over the lazy dog"
WIDTHS = [0.5, 1, 1.5, 2, 3, 4.5, 6, 8, 8.43, 9.14, 10, 11.5, 13, 16, 20, 30]


def widths(book):
    s = book.sheet("Widths", f"{column(len(WIDTHS) + 2)}6")
    for i, w in enumerate(WIDTHS):
        s.col(i + 1, width=w)
    s.col(len(WIDTHS) + 2, hidden=True)             # one hidden; the one after keeps the default
    for c in range(len(WIDTHS) + 3):
        s.cell(0, c, "0000000000")
        s.cell(1, c, 3.14159265358979)
        s.cell(2, c, 123456789)
        s.cell(3, c, 0.000123456)
        s.cell(4, c, 45000.75, book.style(fmt="d mmmm yyyy"))
        s.cell(5, c, -1234.5, book.style(fmt="#,##0.00"))


def geometry(book):
    """Widths, heights and defaults: what every Normal font is tried with."""
    widths(book)

    s = book.sheet("Heights", "C12")
    for i, size in enumerate([6, 8, 11, 14, 20, 36]):
        s.cell(i, 0, f"Size {size}", book.style(font=f'<sz val="{size}"/><name val="{book.normal_name}"/>'))
    s.cell(6, 0, LONG + " " + LONG, book.style(align={"wrapText": "1"}))
    s.row(7, height=30)
    s.cell(7, 0, "ht 30")
    s.row(8, height=24, custom=False)
    s.cell(8, 0, "ht 24, not custom")
    s.row(9, hidden=True)
    s.cell(9, 0, "hidden")
    s.row(10, height=6)
    s.cell(10, 0, "ht 6")
    s.cell(11, 0, "after")
    s.col(1, width=20)

    # Every size, each in a row of its own, with a row absent from the file after each: autofit and standard heights.
    sizes = list(range(6, 41)) + [44, 48, 54, 60, 72]
    s = book.sheet("Sizes", f"C{2 * len(sizes) + 6}")
    name = book.normal_name
    for i, size in enumerate(sizes):
        s.cell(2 * i, 0, f"Size {size}", book.style(font=f'<sz val="{size}"/><name val="{name}"/>'))
        s.cell(2 * i, 1, size)
    at = 2 * len(sizes)
    s.cell(at, 0, "One\nTwo", book.style(align={"wrapText": "1"}))
    s.cell(at + 1, 0, "One\nTwo\nThree", book.style(align={"wrapText": "1"}))
    s.cell(at + 2, 0, "One\nTwo\nThree\nFour\nFive", book.style(align={"wrapText": "1"}))
    s.cell(at + 3, 0, "Not wrapped\nTwo")
    big = book.style(font=f'<sz val="20"/><name val="{name}"/>', align={"wrapText": "1"})
    s.cell(at + 4, 0, "One\nTwo", big)

    s = book.sheet("Default 15", "C3", format_pr='defaultColWidth="15" defaultRowHeight="20" customHeight="1"')
    for r in range(3):
        for c in range(3):
            s.cell(r, c, r * 3 + c)
    s = book.sheet("Base 12", "C3", format_pr='baseColWidth="12" defaultRowHeight="15"')
    for r in range(3):
        for c in range(3):
            s.cell(r, c, r * 3 + c)


def everything_else(book):
    """Alignment, spilling, fonts, fills, borders, merges and formats, in the workbook of Excel's default font."""
    st = book.style
    s = book.sheet("Align", "H14")
    s.col(1, 8, width=14)
    for r in range(14):
        s.row(r, height=40)
    horizontals = [None, "left", "center", "right", "fill", "justify", "centerContinuous", "distributed"]
    for c, h in enumerate(horizontals):
        a = {"horizontal": h} if h else {}
        s.cell(0, c, "Text", st(align=a))
        s.cell(1, c, 1234.5, st(align=a))
        s.cell(2, c, True, st(align=a))
        s.cell(3, c, "ab", st(align=a))
    for c, v in enumerate(["top", "center", "bottom", "justify", "distributed"]):
        s.cell(4, c, "Text", st(align={"vertical": v}))
        s.cell(5, c, LONG, st(align={"vertical": v, "wrapText": "1"}))
    for c, (h, n) in enumerate([("left", 1), ("left", 2), ("left", 5), ("right", 1), ("right", 3), ("distributed", 1)]):
        s.cell(6, c, "Indented", st(align={"horizontal": h, "indent": n}))
        s.cell(7, c, 99, st(align={"horizontal": h, "indent": n}))
    for c, rot in enumerate([45, 90, 135, 180, 255, 30, 1]):
        s.cell(8, c, "Turned", st(align={"textRotation": rot}))
    s.cell(9, 0, LONG, st(align={"shrinkToFit": "1"}))
    s.cell(9, 1, 123456789.123, st(fmt="#,##0.00", align={"shrinkToFit": "1"}))
    s.cell(9, 2, LONG, st(align={"wrapText": "1", "horizontal": "center"}))
    s.cell(9, 3, LONG, st(align={"wrapText": "1", "horizontal": "right", "vertical": "top"}))
    s.cell(9, 4, "Line one\nLine two", st(align={"wrapText": "1"}))
    s.cell(9, 5, "Line one\nLine two")
    s.cell(10, 0, LONG, st(align={"horizontal": "justify"}))
    s.cell(10, 1, LONG, st(align={"horizontal": "justify", "vertical": "top"}))

    s = book.sheet("Spill", "J14")
    s.cell(0, 0, LONG)                                  # rightwards over empty cells
    s.cell(1, 0, LONG)
    s.cell(1, 2, "stop")                                # stopped by a value
    s.cell(2, 4, LONG, st(align={"horizontal": "right"}))   # leftwards
    s.cell(3, 4, LONG, st(align={"horizontal": "center"}))  # both ways
    s.cell(4, 4, LONG, st(align={"horizontal": "center"}))
    s.cell(4, 3, "x")                                   # centred, blocked on the left
    s.cell(5, 0, LONG)
    s.cell(5, 1, None, st(fill='<patternFill patternType="solid"><fgColor rgb="FFFFFF00"/></patternFill>'))  # over a fill
    s.cell(6, 0, LONG)
    s.cell(6, 2, "")                                    # an empty string stops it
    s.cell(7, 0, LONG)
    s.merge("C8:D8")                                    # a merged block stops it
    s.cell(8, 0, 12345678901234567890)                  # numbers don't spill
    s.cell(9, 0, LONG, st(align={"horizontal": "fill"}))
    s.cell(10, 0, LONG, st(align={"indent": 2, "horizontal": "left"}))
    s.cell(11, 9, LONG)                                 # at the block's edge
    s.cell(12, 0, LONG, st(font='<b/><sz val="14"/><name val="Calibri"/>'))
    s.cell(13, 2, LONG, st(align={"horizontal": "right"}))  # leftwards, stopped by the sheet's edge

    s = book.sheet("Fonts", "D16")
    s.col(1, 4, width=24)
    fonts = [("<b/>", ""), ("<i/>", ""), ("<u/>", ""), ('<u val="double"/>', ""), ('<u val="singleAccounting"/>', ""),
             ("<strike/>", ""), ('<vertAlign val="superscript"/>', ""), ('<vertAlign val="subscript"/>', ""),
             ("", '<color rgb="FFC00000"/>'), ("", '<color theme="4"/>'), ("", '<color theme="4" tint="0.39997558519241921"/>'),
             ("", '<color indexed="12"/>')]
    for r, (before, color) in enumerate(fonts):
        s.cell(r, 0, "Sample 123", st(font=before + '<sz val="11"/>' + color + '<name val="Calibri"/>'))
    for c, (name, size) in enumerate([("Arial", 10), ("Times New Roman", 12), ("Courier New", 10)]):
        s.cell(12, c, "Sample 123", st(font=f'<sz val="{size}"/><name val="{name}"/>'))
    s.cell(13, 0, rich=[("Plain ", None), ("bold ", '<rFont val="Calibri"/><b/><sz val="11"/>'),
                         ("red", '<rFont val="Calibri"/><color rgb="FFFF0000"/><sz val="11"/>'),
                         (" big", '<rFont val="Calibri"/><sz val="16"/>')])
    s.cell(14, 0, rich=[("H", None), ("2", '<rFont val="Calibri"/><sz val="11"/><vertAlign val="subscript"/>'),
                         ("O and x", None), ("2", '<rFont val="Calibri"/><sz val="11"/><vertAlign val="superscript"/>')])
    s.cell(15, 0, "Hyperlink style", st(font='<u/><sz val="11"/><color theme="10"/><name val="Calibri"/>'))

    s = book.sheet("Fills", "F5")
    patterns = ["solid", "darkGray", "mediumGray", "lightGray", "gray125", "gray0625", "darkHorizontal", "darkVertical",
                "darkDown", "darkUp", "darkGrid", "darkTrellis", "lightHorizontal", "lightVertical", "lightDown",
                "lightUp", "lightGrid", "lightTrellis"]
    for i, p in enumerate(patterns):
        s.cell(i // 6, i % 6, p, st(fill=f'<patternFill patternType="{p}"><fgColor rgb="FF4472C4"/><bgColor rgb="FFFFFF00"/></patternFill>'))
    for i, (theme, tint) in enumerate([(4, 0), (4, 0.8), (4, -0.5), (5, 0.6), (9, 0), (0, -0.15)]):
        t = f' tint="{tint}"' if tint else ""
        s.cell(3, i, "theme", st(fill=f'<patternFill patternType="solid"><fgColor theme="{theme}"{t}/><bgColor indexed="64"/></patternFill>'))
    s.cell(4, 0, "white", st(fill='<patternFill patternType="solid"><fgColor rgb="FFFFFFFF"/></patternFill>'))
    s.cell(4, 1, "no fg", st(fill='<patternFill patternType="solid"/>'))
    s.cell(4, 2, "indexed", st(fill='<patternFill patternType="solid"><fgColor indexed="44"/></patternFill>'))

    s = book.sheet("Borders", "I9")
    styles = ["thin", "medium", "thick", "double", "hair", "dotted", "dashed", "dashDot", "dashDotDot",
              "mediumDashed", "mediumDashDot", "mediumDashDotDot", "slantDashDot"]
    for i, b in enumerate(styles):
        edge = f'<left style="{b}"><color rgb="FF000000"/></left><right style="{b}"><color rgb="FF000000"/></right>' \
               f'<top style="{b}"><color rgb="FF000000"/></top><bottom style="{b}"><color rgb="FF000000"/></bottom><diagonal/></border>'
        s.cell(1 + 2 * (i // 4), 1 + 2 * (i % 4), b, st(border=">" + edge))
    s.cell(7, 1, "red bottom", st(border='><left/><right/><top/><bottom style="medium"><color rgb="FFFF0000"/></bottom><diagonal/></border>'))
    s.cell(7, 2, None, st(border='><left/><right/><top style="thin"><color rgb="FF0000FF"/></top><bottom/><diagonal/></border>'))
    s.cell(8, 1, "diag", st(border=' diagonalUp="1" diagonalDown="1"><left/><right/><top/><bottom/><diagonal style="thin"><color rgb="FF000000"/></diagonal></border>'))
    s.cell(8, 3, "thick right", st(border='><left/><right style="thick"/><top/><bottom/><diagonal/></border>'))
    s.cell(8, 4, "thin left", st(border='><left style="thin"/><right/><top/><bottom/><diagonal/></border>'))

    s = book.sheet("Merges", "F10")
    box = '><left style="medium"/><right style="medium"/><top style="medium"/><bottom style="medium"/><diagonal/></border>'
    s.cell(0, 0, "Merged and centred", st(align={"horizontal": "center", "vertical": "center"}, border=box))
    for r in range(0, 3):
        for c in range(0, 3):
            if (r, c) != (0, 0):
                s.cell(r, c, None, st(border=box))
    s.merge("A1:C3")
    s.cell(4, 0, LONG, st(align={"wrapText": "1", "vertical": "top"}))
    s.merge("A5:B7")
    s.cell(4, 3, "Fill", st(fill='<patternFill patternType="solid"><fgColor rgb="FFDDEBF7"/></patternFill>'))
    s.merge("D5:F6")
    s.cell(8, 0, 1234567, st(fmt="#,##0"))
    s.merge("A9:B9")
    s.cell(9, 0, LONG)
    s.merge("A10:B10")

    s = book.sheet("Formats", "C12")
    s.col(1, width=16)
    s.col(2, width=8)
    s.col(3, width=4)
    acct = '_-£* #,##0.00_-;-£* #,##0.00_-;_-£* "-"??_-;_-@_-'
    for r, (v, f) in enumerate([(1234.5, acct), (-1234.5, acct), (0, acct), ("text", acct), (-5, "#,##0;[Red]-#,##0"),
                                (5, "[Blue]0;[Red]-0"), (12, "0*x"), ("ab", "@*-"), (3, "* 0"), (45000.75, "d mmmm yyyy h:mm"),
                                (1e15, "0"), (0.5, "[Color10]0%")]):
        for c, w in enumerate([None, None, None]):
            s.cell(r, c, v, st(fmt=f))

    s = book.sheet("No grid", "C3", grid=False)
    s.cell(0, 0, "No gridlines")
    s.cell(2, 2, 3)


# Turned text: each angle (textRotation: 1-90 up, 91-180 down) in each alignment, in a few fonts.
ANGLES = [1, 10, 20, 30, 45, 60, 75, 89, 90, 91, 100, 120, 135, 150, 165, 179, 180]
TURNED_FONTS = [("Calibri 11", "Calibri", 11), ("Arial 10", "Arial", 10), ("Times 12", "Times New Roman", 12)]


def turned(book):
    places = [{}, {"vertical": "center"}, {"vertical": "top"}, {"horizontal": "center"}, {"horizontal": "right"},
              {"horizontal": "left", "indent": 1}]
    for name, face, size in TURNED_FONTS:
        s = book.sheet(name, f"{column(len(places) - 1)}{len(ANGLES)}")
        s.col(1, len(places), width=16)
        for r, angle in enumerate(ANGLES):
            s.row(r, height=90)
            for c, place in enumerate(places):
                s.cell(r, c, "Turned", book.style(font=f'<sz val="{size}"/><name val="{face}"/>',
                                                  align={**place, "textRotation": angle}))


# Numbers too wide for their column: the hashes formats with paddings show, and digits in columns narrower than one.
HASH_WIDTHS = [1, 2, 3, 4, 5, 6, 7, 8, 10, 12]
HASH_FORMATS = ['_-£* #,##0.00_-;-£* #,##0.00_-;_-£* "-"??_-;_-@_-', '_(* #,##0.00_);_(* (#,##0.00);_(* "-"??_);_(@_)',
                "_W0", "_W_W0", "_-0", "0_-", "0_W", "#,##0.00", "0", "?0", "0??", "* 0", "d mmmm yyyy", "General"]


def hashes(book):
    s = book.sheet("Hashes", f"{column(len(HASH_WIDTHS) - 1)}{2 * len(HASH_FORMATS)}")
    for c, w in enumerate(HASH_WIDTHS):
        s.col(c + 1, width=w)
    for r, f in enumerate(HASH_FORMATS):
        for k, v in enumerate([1234567.89, -1234567.89]):
            for c in range(len(HASH_WIDTHS)):
                s.cell(2 * r + k, c, 45000.75 if f.startswith("d ") else v, book.style(fmt=f))


# The faces whose line height Excel is asked for, each at sizes large enough to give it to a thousandth.
FACES = ["Calibri", "Calibri Light", "Aptos", "Aptos Narrow", "Aptos Display", "Arial", "Arial Narrow", "Arial Black",
         "Times New Roman", "Cambria", "Candara", "Consolas", "Constantia", "Corbel", "Courier New", "Garamond",
         "Georgia", "Tahoma", "Verdana", "Trebuchet MS", "Century Gothic", "Helvetica", "Helvetica Neue",
         "Gill Sans MT", "Book Antiqua", "Palatino Linotype", "Lucida Console", "Franklin Gothic Book",
         "Comic Sans MS", "Impact", "Segoe UI", "Menlo", "Avenir Next", "Futura", "Optima", "Baskerville",
         "American Typewriter", "Courier", "Times", "Geneva", "Lucida Grande", "Microsoft Sans Serif",
         "Century Schoolbook", "Rockwell", "Bookman Old Style", "MS Gothic", "Hiragino Sans", "PingFang SC",
         "Sitka Text", "Grandview", "Seaford", "Tenorite", "Skeena", "Bierstadt", "Abadi", "No Such Font"]
FACE_SIZES = [100, 250, 409]


def faces(book):
    s = book.sheet("Faces", f"D{len(FACES)}")
    for r, face in enumerate(FACES):
        for c, size in enumerate(FACE_SIZES):
            s.cell(r, c, "Hg", book.style(font=f'<sz val="{size}"/><name val="{face}"/>'))
        s.cell(r, len(FACE_SIZES), face)


BOOKS = [("Calibri", "Calibri", 11), ("AptosNarrow", "Aptos Narrow", 11), ("Arial", "Arial", 10),
         ("Times", "Times New Roman", 12), ("Calibri14", "Calibri", 14)]
# Normal fonts whose digit sets the column widths: widths only.
WIDTH_BOOKS = [("Calibri8", "Calibri", 8), ("Calibri9", "Calibri", 9), ("Calibri10", "Calibri", 10),
               ("Calibri12", "Calibri", 12), ("Calibri16", "Calibri", 16), ("Calibri20", "Calibri", 20),
               ("Arial8", "Arial", 8), ("Arial12", "Arial", 12), ("Arial14", "Arial", 14),
               ("AptosNarrow12", "Aptos Narrow", 12), ("Aptos11", "Aptos", 11), ("Times10", "Times New Roman", 10),
               ("CourierNew10", "Courier New", 10), ("Verdana10", "Verdana", 10), ("Cambria11", "Cambria", 11),
               ("Tahoma10", "Tahoma", 10), ("Georgia11", "Georgia", 11), ("Helvetica12", "Helvetica", 12)]

# Workbooks of cases only pictures settle. Excel answers each range from the workbook's active sheet when none is
# activated (and activating one brings Excel forward), so a probe's other sheets must lay out as its first does.
PROBES = [("Turned", "Calibri", 11), ("Hashes", "Calibri", 11)]


def main(out):
    os.makedirs(out, exist_ok=True)
    cases = []
    only = set(sys.argv[2:])
    chosen = [b for b in BOOKS + WIDTH_BOOKS + [("Faces", "Calibri", 11)] + PROBES if not only or b[0] in only]
    if only:
        chosen.sort(key=lambda b: sys.argv[2:].index(b[0]))       # in the order asked
    for name, font, size in chosen:
        book = Book("Layout" + name, font, size)
        if name == "Faces":
            faces(book)
        elif name == "Turned":
            turned(book)
        elif name == "Hashes":
            hashes(book)
        elif (name, font, size) in WIDTH_BOOKS:
            widths(book)
        else:
            geometry(book)
        if name == "Calibri":
            everything_else(book)
        book.write(out)
        pictures = (name, font, size) in BOOKS + PROBES
        cases.append({"workbook": book.name + ".xlsx", "pictures": pictures,
                      "sheets": [{"name": s.name, "range": f"A1:{s.last}"} for s in book.sheets]})
    json.dump(cases, open(os.path.join(out, "cases.json"), "w"), indent=1)

    # Excel's answer, as lines: one per sheet ("SHEET workbook|sheet"), then "COL index width left", "ROW index
    # height top", "CELL ref<US>text", and the picture written to OUT/<workbook>-<sheet>.pdf.
    for case in cases:
        wb = case["workbook"]
        lines = ['set out to ""', 'set US to (ASCII character 31)', 'tell application "Microsoft Excel"']
        for sh in case["sheets"]:
            pdf = os.path.join(out, f'{wb[:-5]}-{sh["name"]}.pdf')
            lines += [
                f'set s to worksheet {json.dumps(sh["name"])} of workbook {json.dumps(wb)}',
                f'set out to out & "SHEET " & {json.dumps(wb + "|" + sh["name"])} & linefeed',
                f'set rg to range {json.dumps(sh["range"])} of s',
                'repeat with i from 1 to count of columns of rg',
                '  set c to column i of rg',
                '  set out to out & "COL " & i & " " & (width of c) & " " & (left position of c) & linefeed',
                'end repeat',
                'repeat with i from 1 to count of rows of rg',
                '  set r to row i of rg',
                '  set out to out & "ROW " & i & " " & (height of r) & " " & (top of r) & linefeed',
                'end repeat',
                'repeat with i from 1 to count of cells of rg',
                '  set c to cell i of rg',
                '  set out to out & "CELL " & (get address of c without row absolute and column absolute) & US & (string value of c) & linefeed',
                'end repeat',
] + ([
                                'copy picture rg appearance screen format picture',
                'delay 0.5',
                # Written by this script, not Excel: Excel's sandbox may not write there.
                'tell current application',
                '  set d to the clipboard as «class PDF »',
                f'  set f to open for access POSIX file {json.dumps(pdf)} with write permission',
                '  set eof f to 0',
                '  write d to f',
                '  close access f',
                'end tell',
            ] if case["pictures"] else []) + [
            ]
        lines.append(f'close workbook {json.dumps(wb)} saving no')
        lines += ['end tell', 'return out']
        open(os.path.join(out, wb[:-5] + ".applescript"), "w").write("\n".join(lines) + "\n")


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit("usage: make.py OUT [WORKBOOK NAMES]")
    main(sys.argv[1])

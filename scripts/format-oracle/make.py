#!/usr/bin/env python3
"""Writes the format oracle's workbook, and the AppleScript that has Excel read it back.

    python3 make.py OUT

OUT/FormatOracle.xlsx holds every value of cases.py in every format: one sheet of custom codes (one per column), one
of the built-in ids, and one per General width. Columns are 120 wide, so nothing Excel shows is cut to "####" but what
truly doesn't fit. OUT/read.applescript asks Excel, which must have the workbook open, for each cell's text as it
shows it (`string value`), and closes the workbook. OUT/layout.json says what's where, for collect.py.

The workbook is written by hand, not by a library, so that each code and built-in id is exactly what's in the file:
typed into Excel through AppleScript, codes are changed (a quoted "$" becomes the local currency, and a code that
matches a built-in becomes the built-in).
"""
import json, os, sys, zipfile
from xml.sax.saxutils import escape, quoteattr
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from cases import VALUES, CODES, BUILTIN, GENERAL_WIDTHS

MAIN = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
REL = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"


def column(n):
    s, n = "", n + 1
    while n:
        n, r = divmod(n - 1, 26)
        s = chr(65 + r) + s
    return s


def main(out):
    os.makedirs(out, exist_ok=True)
    rows = len(VALUES)
    numfmts = "".join(f'<numFmt numFmtId="{164 + i}" formatCode={quoteattr(code)}/>' for i, code in enumerate(CODES))
    # Style 0 is General; then one per custom code, then one per built-in id.
    ids = [0] + [164 + i for i in range(len(CODES))] + BUILTIN
    xfs = "".join(f'<xf numFmtId="{i}" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>' for i in ids)
    styles = (f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<styleSheet xmlns="{MAIN}">'
              f'<numFmts count="{len(CODES)}">{numfmts}</numFmts>'
              '<fonts count="1"><font><sz val="12"/><name val="Aptos Narrow"/></font></fonts>'
              '<fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills>'
              '<borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>'
              '<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>'
              f'<cellXfs count="{len(ids)}">{xfs}</cellXfs>'
              '<cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>')

    def cell(ref, value, style):
        if isinstance(value, str):
            return f'<c r="{ref}" s="{style}" t="inlineStr"><is><t>{escape(value)}</t></is></c>'
        return f'<c r="{ref}" s="{style}"><v>{repr(float(value))}</v></c>'

    def sheet(styles_per_column, width):
        data = "".join(f'<row r="{r + 1}">' + "".join(cell(f"{column(c)}{r + 1}", v, s) for c, s in enumerate(styles_per_column)) + "</row>"
                       for r, v in enumerate(VALUES))
        cols = f'<cols><col min="1" max="{len(styles_per_column)}" width="{width}" customWidth="1"/></cols>' if width else ""
        return f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<worksheet xmlns="{MAIN}">{cols}<sheetData>{data}</sheetData></worksheet>'

    sheets = [("Custom", sheet([1 + i for i in range(len(CODES))], 120)),
              ("Builtin", sheet([1 + len(CODES) + i for i in range(len(BUILTIN))], 120))]
    sheets += [(f"General {w or 'default'}", sheet([0], w)) for w in GENERAL_WIDTHS]

    types = ('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
             '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
             '<Default Extension="xml" ContentType="application/xml"/>'
             '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
             '<Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'
             + "".join(f'<Override PartName="/xl/worksheets/sheet{i + 1}.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
                       for i in range(len(sheets))) + "</Types>")
    workbook = (f'<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<workbook xmlns="{MAIN}" xmlns:r="{REL}"><sheets>'
                + "".join(f'<sheet name="{n}" sheetId="{i + 1}" r:id="rId{i + 1}"/>' for i, (n, _) in enumerate(sheets)) + "</sheets></workbook>")
    relationships = ('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
                     + "".join(f'<Relationship Id="rId{i + 1}" Type="{REL}/worksheet" Target="worksheets/sheet{i + 1}.xml"/>' for i in range(len(sheets)))
                     + f'<Relationship Id="rIdS" Type="{REL}/styles" Target="styles.xml"/></Relationships>')
    with zipfile.ZipFile(os.path.join(out, "FormatOracle.xlsx"), "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr("[Content_Types].xml", types)
        z.writestr("_rels/.rels", '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\n<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
                   f'<Relationship Id="rId1" Type="{REL}/officeDocument" Target="xl/workbook.xml"/></Relationships>')
        z.writestr("xl/workbook.xml", workbook)
        z.writestr("xl/_rels/workbook.xml.rels", relationships)
        z.writestr("xl/styles.xml", styles)
        for i, (_, xml) in enumerate(sheets):
            z.writestr(f"xl/worksheets/sheet{i + 1}.xml", xml)

    widths = [len(CODES), len(BUILTIN)] + [1] * len(GENERAL_WIDTHS)
    script = ['tell application "Microsoft Excel"', 'set wb to workbook "FormatOracle.xlsx"', 'set out to ""',
              "set AppleScript's text item delimiters to (ASCII character 31)"]
    for (name, _), n in zip(sheets, widths):
        script += [f'set t to string value of range "A1:{column(n - 1)}{rows}" of worksheet "{name}" of wb',
                   f'set out to out & "SHEET {name}" & (ASCII character 30)',
                   "repeat with aRow in t", "set out to out & (aRow as text) & (ASCII character 30)", "end repeat",
                   f'set out to out & "WIDTH " & (column width of range "A1" of worksheet "{name}" of wb as text) & (ASCII character 30)']
    script += ["close wb saving no", "end tell", "return out"]
    open(os.path.join(out, "read.applescript"), "w").write("\n".join(script))
    json.dump({"values": VALUES, "codes": CODES, "builtin": BUILTIN, "sheets": [n for n, _ in sheets]},
              open(os.path.join(out, "layout.json"), "w"), ensure_ascii=False)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage: make.py OUT")
    main(sys.argv[1])

#!/usr/bin/env python3
"""Turns what Excel answered (read.applescript's output) into the tests' fixture.

    python3 collect.py OUT "Excel for the Mac 16 (English, United Kingdom)" > ExcelFormats.json

OUT is make.py's folder, with Excel's answer in OUT/raw.txt: cells parted by ASCII 31, rows by ASCII 30.
"""
import json, os, sys


def main(out, excel):
    layout = json.load(open(os.path.join(out, "layout.json")))
    values = layout["values"]
    raw = open(os.path.join(out, "raw.txt"), encoding="utf-8").read().split("\x1e")
    blocks, widths, at = {}, {}, 0
    while at < len(raw):
        if raw[at].startswith("SHEET "):
            name = raw[at][6:]
            blocks[name] = [row.split("\x1f") for row in raw[at + 1: at + 1 + len(values)]]
            at += 1 + len(values)
            widths[name] = float(raw[at][6:].replace(",", "."))
        at += 1
    for name in layout["sheets"]:
        if name not in blocks or len(blocks[name]) != len(values):
            sys.exit(f"Excel's answer has no sheet {name!r}, or not all its rows")
    custom = [{"code": code, "value": values[r], "excel": blocks["Custom"][r][c]}
              for c, code in enumerate(layout["codes"]) for r in range(len(values))]
    builtin = [{"id": i, "value": values[r], "excel": blocks["Builtin"][r][c]}
               for c, i in enumerate(layout["builtin"]) for r in range(len(values))]
    general = [{"width": widths[n], "value": values[r], "excel": blocks[n][r][0]}
               for n in layout["sheets"] if n.startswith("General") for r in range(len(values))]
    source = (f"{excel}, opening a workbook of these values and formats and giving each cell's text through "
              "AppleScript's string value. Custom and built-in formats in columns 120 wide; General at several widths.")
    json.dump({"source": source, "custom": custom, "builtin": builtin, "general": general},
              sys.stdout, ensure_ascii=False, indent=0)


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit('usage: collect.py OUT "which Excel, in which language and region" > ExcelFormats.json')
    main(sys.argv[1], sys.argv[2])

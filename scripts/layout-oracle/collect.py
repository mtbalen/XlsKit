#!/usr/bin/env python3
"""Turns Excel's answer (ask.applescript's output, OUT/raw.txt) into the tests' fixture, and copies the workbooks and
Excel's pictures beside it.

    python3 collect.py OUT FIXTURES "Excel for the Mac 16.x"

Writes FIXTURES/ExcelLayout.json and FIXTURES/Layout/: each workbook, and each sheet's picture as Excel copies it.
"""
import json, os, shutil, sys


def main(out, fixtures, excel):
    cases = json.load(open(os.path.join(out, "cases.json")))
    raw = open(os.path.join(out, "raw.txt"), encoding="utf-8").read()
    sheets, current = {}, None
    for line in raw.split("\n"):
        if line.startswith("SHEET "):
            current = {"columns": [], "rows": [], "cells": {}}
            sheets[line[6:]] = current
        elif line.startswith("COL ") or line.startswith("ROW "):
            _, _, size, start = line.split(" ")
            key = "columns" if line.startswith("COL ") else "rows"
            current[key].append([float(size.replace(",", ".")), float(start.replace(",", "."))])
        elif line.startswith("CELL "):
            ref, text = line[5:].split("\x1f", 1)
            if text:
                current["cells"][ref] = text
    target = os.path.join(fixtures, "Layout")
    os.makedirs(target, exist_ok=True)
    books = []
    for case in cases:
        wb = case["workbook"]
        shutil.copy(os.path.join(out, wb), os.path.join(target, wb))
        entries = []
        for sh in case["sheets"]:
            key = wb + "|" + sh["name"]
            if key not in sheets:
                sys.exit(f"Excel's answer has no sheet {key!r}")
            picture = f'{wb[:-5]}-{sh["name"]}.pdf' if case.get("pictures") else None
            if picture:
                shutil.copy(os.path.join(out, picture), os.path.join(target, picture))
            entries.append({"name": sh["name"], "range": sh["range"], "picture": picture, **sheets[key]})
        books.append({"workbook": wb, "sheets": entries})
    source = (f"{excel}: each workbook opened, each sheet's columns and rows given in points (width and left, height "
              "and top), each cell's text as shown (string value), and the block copied as a picture (PDF).")
    # Workbooks not asked about this time keep their earlier answer.
    path = os.path.join(fixtures, "ExcelLayout.json")
    if os.path.exists(path):
        asked = {b["workbook"] for b in books}
        books = [b for b in json.load(open(path))["workbooks"] if b["workbook"] not in asked] + books
    with open(path, "w") as f:
        json.dump({"source": source, "workbooks": books}, f, ensure_ascii=False, indent=0)


if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit('usage: collect.py OUT FIXTURES "which Excel"')
    main(*sys.argv[1:])

"""Runs XlsKit (the dump tool) and openpyxl over a corpus of workbooks and compares them. Usage: drive.py CORPUS OUT"""
import json, os, subprocess, sys, math, datetime, concurrent.futures as cf

CORPUS, OUT = sys.argv[1], sys.argv[2]
DUMP = os.path.join(os.path.dirname(os.path.abspath(__file__)), ".build/release/dump")
EXT = (".xlsx", ".xlsm", ".xltx", ".xltm")

OPENPYXL = r'''
import sys, json, datetime, warnings
warnings.simplefilter("ignore")
import openpyxl
from openpyxl.utils.datetime import to_excel
path = sys.argv[1]
out = {}
try:
    wb = openpyxl.load_workbook(path, data_only=True)
    wf = openpyxl.load_workbook(path, data_only=False)
    epoch = wb.epoch
    sheets = []
    for name in wb.sheetnames:
        ws = wb[name]; wsf = wf[name]
        info = {"name": name, "state": ws.sheet_state, "cells": {}, "formulas": {}, "merged": []}
        if hasattr(ws, "iter_rows"):
            for row in ws.iter_rows():
                for c in row:
                    v = c.value
                    if v is None: continue
                    if isinstance(v, bool): v = ["b", v]
                    elif isinstance(v, (int, float)): v = ["n", float(v)]
                    elif isinstance(v, (datetime.datetime, datetime.date, datetime.time, datetime.timedelta)):
                        try: v = ["n", float(to_excel(v, epoch))]
                        except Exception as e: v = ["?", repr(v)]
                    elif c.data_type == "e": v = ["e", str(v)]
                    else: v = ["s", str(v)]
                    info["cells"][c.coordinate] = v
            for row in wsf.iter_rows():
                for c in row:
                    f = c.value
                    if isinstance(f, str) and c.data_type == "f": info["formulas"][c.coordinate] = f[1:] if f.startswith("=") else f
                    elif hasattr(f, "text") and f.text: info["formulas"][c.coordinate] = f.text[1:] if f.text.startswith("=") else f.text
            info["merged"] = sorted(str(r) for r in ws.merged_cells.ranges)
        sheets.append(info)
    out = {"sheets": sheets, "date1904": epoch.year == 1904}
except Exception as e:
    out = {"error": type(e).__name__ + ": " + str(e)[:200]}
sys.stdout.write(json.dumps(out))
'''

def run(args, timeout):
    try:
        p = subprocess.run(args, capture_output=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        return {"hang": True}
    if p.returncode != 0:
        return {"crash": p.returncode, "stderr": p.stderr.decode(errors="replace")[-600:]}
    try:
        return json.loads(p.stdout)
    except Exception:
        return {"crash": "bad output", "stderr": p.stderr.decode(errors="replace")[-600:]}

def same(a, b):
    if a[0] != b[0]:
        return False
    if a[0] == "n":
        x, y = a[1], b[1]
        return x == y or abs(x - y) <= 1e-9 * max(1, abs(x), abs(y))
    return a[1] == b[1]

def compare(path):
    x = run([DUMP, path], 60)
    o = run([sys.executable, "-I", "-c", OPENPYXL, path], 120)
    r = {"file": os.path.relpath(path, CORPUS)}
    if "hang" in x or "crash" in x:
        r["xls"] = x; return r
    if "error" in x:
        r["refused"] = x["error"]; r["openpyxl"] = o.get("error") or ("hang" if "hang" in o else "crash" if "crash" in o else "read it")
        return r
    if "sheets" not in o:
        r["openpyxlOnly"] = o.get("error") or str(o)[:200]
        return r
    problems = []
    if not x.get("rewriteSame"): problems.append("rewrite not byte for byte")
    xs = {s["name"]: s for s in x["sheets"]}
    names_x = [s["name"] for s in x["sheets"]]; names_o = [s["name"] for s in o["sheets"]]
    if names_x != names_o: problems.append(f"sheets {names_x} vs openpyxl {names_o}")
    for so in o["sheets"]:
        sx = xs.get(so["name"])
        if not sx: continue
        if sx["state"] != so["state"]: problems.append(f"{so['name']}: state {sx['state']} vs {so['state']}")
        cx = {c[0]: c[1] for c in sx["cells"] if c[1] is not None}
        fx = {c[0]: c[2] for c in sx["cells"] if c[2] is not None}
        diff = []
        for ref, v in so["cells"].items():
            if ref not in cx: diff.append(f"{ref}: missing, openpyxl {v}")
            elif not same(cx[ref], v): diff.append(f"{ref}: {cx[ref]} vs openpyxl {v}")
        for ref in cx.keys() - so["cells"].keys():
            diff.append(f"{ref}: {cx[ref]} extra")
        fdiff = []
        for ref, f in so["formulas"].items():
            if fx.get(ref) != f: fdiff.append(f"{ref}: {fx.get(ref)!r} vs openpyxl {f!r}")
        for ref in fx.keys() - so["formulas"].keys():
            fdiff.append(f"{ref}: {fx[ref]!r} extra formula")
        if diff: problems.append(f"{so['name']}: {len(diff)} values differ, e.g. " + "; ".join(diff[:4]))
        if fdiff: problems.append(f"{so['name']}: {len(fdiff)} formulas differ, e.g. " + "; ".join(fdiff[:4]))
        if so["merged"] and sorted(sx["merged"]) != so["merged"]: problems.append(f"{so['name']}: merges differ")
    if problems: r["problems"] = problems
    return r

files = sorted(os.path.join(d, f) for d, _, fs in os.walk(CORPUS) for f in fs if f.lower().endswith(EXT))
with cf.ThreadPoolExecutor(max_workers=8) as pool:
    results = list(pool.map(compare, files))
json.dump(results, open(OUT, "w"), indent=1, ensure_ascii=False)
count = lambda k: sum(1 for r in results if k in r)
print(f"{len(results)} files: crashes/hangs {count('xls')}, refused {count('refused')}, openpyxl-only refusals {count('openpyxlOnly')}, with differences {count('problems')}, clean {sum(1 for r in results if len(r) == 1)}")

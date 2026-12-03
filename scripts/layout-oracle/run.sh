#!/bin/sh
# Asks Excel for the Mac how it lays out every case in make.py, and writes the answer as the tests' fixture:
# Tests/XlsKitTests/Fixtures/ExcelLayout.json, with the workbooks and Excel's pictures in Fixtures/Layout.
#
#     scripts/layout-oracle/run.sh "Excel for the Mac 16.x" [WORKBOOK NAMES]
#
# Workbooks open in the background (open -g) and no sheet is activated, so Excel isn't brought to the front. The run
# stops after five minutes (LIMIT seconds); answers already given are kept.
#
# Excel opens each workbook (from Finder's side, so its sandbox may read them), answers, and closes them unsaved.
# Nothing else may be open in Excel while it runs: pictures go through the clipboard.
set -e
here=$(cd "$(dirname "$0")" && pwd)
[ $# -ge 1 ] || { echo "usage: $0 \"which Excel\" [WORKBOOK NAMES]" >&2; exit 2; }
excel=$1; shift
limit=${LIMIT:-300}
start=$(date +%s)
out=$(mktemp -d)
python3 -I "$here/make.py" "$out" "$@"
# One workbook at a time: opened, asked, closed.
: > "$out/raw.txt"
asked=""
for name in $(python3 -I -c 'import json, sys; print(" ".join(c["workbook"] for c in json.load(open(sys.argv[1]))))' "$out/cases.json"); do
    book="$out/$name"
    [ $(( $(date +%s) - start )) -lt $(( limit - 30 )) ] || { echo "Stopped at $limit seconds; not asked: $name and after." >&2; break; }
    open -g -a "Microsoft Excel" "$book"
    for _ in $(seq 1 60); do
        osascript -e 'tell application "Microsoft Excel" to get name of every workbook' 2>/dev/null | tr ',' '\n' | sed 's/^ *//' | grep -qx "$name" && break
        sleep 1
    done
    sleep 2
    osascript "$out/${name%.xlsx}.applescript" >> "$out/raw.txt"
    asked="$asked ${name%.xlsx}"
done
# Only what was answered goes into the fixture.
python3 -I - "$out" $asked <<'PY'
import json, os, sys
out, asked = sys.argv[1], {n + ".xlsx" for n in sys.argv[2:]}
path = os.path.join(out, "cases.json")
json.dump([c for c in json.load(open(path)) if c["workbook"] in asked], open(path, "w"))
PY
python3 -I "$here/collect.py" "$out" "$here/../../Tests/XlsKitTests/Fixtures" "$excel"
rm -rf "$out"
echo "Written Tests/XlsKitTests/Fixtures/ExcelLayout.json and Fixtures/Layout; run swift test."

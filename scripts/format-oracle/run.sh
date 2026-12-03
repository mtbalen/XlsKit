#!/bin/sh
# Asks Excel for the Mac how it shows every case in cases.py, and writes the answer as the tests' fixture.
#
#     scripts/format-oracle/run.sh "Excel for the Mac 16 (English, United Kingdom)"
#
# Excel opens the workbook (opened from Finder's side, so Excel's sandbox may read it), is asked for each cell's
# text, and closes it unsaved. Excel shows some formats as the Mac's language and region are set: say which in the
# argument, and match the tests' XlsDisplayOptions to them.
set -e
here=$(cd "$(dirname "$0")" && pwd)
[ $# -eq 1 ] || { echo "usage: $0 \"which Excel, in which language and region\"" >&2; exit 2; }
out=$(mktemp -d)
python3 "$here/make.py" "$out"
open -a "Microsoft Excel" "$out/FormatOracle.xlsx"
for _ in $(seq 1 60); do
    osascript -e 'tell application "Microsoft Excel" to get name of every workbook' 2>/dev/null | grep -q FormatOracle && break
    sleep 1
done
osascript "$out/read.applescript" > "$out/raw.txt"
python3 "$here/collect.py" "$out" "$1" > "$here/../../Tests/XlsKitTests/Fixtures/ExcelFormats.json"
rm -rf "$out"
echo "Written Tests/XlsKitTests/Fixtures/ExcelFormats.json; run swift test."

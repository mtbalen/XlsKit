#!/bin/sh
# Reads every workbook in other projects' test files with XlsKit and with openpyxl, and compares them.
# Usage: scripts/corpus/run.sh [CORPUS]   (CORPUS defaults to a folder in $TMPDIR; fetched there if missing)
# Needs git, Python 3 and openpyxl (pip install openpyxl). Writes report.json beside the corpus.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
corpus=${1:-${TMPDIR:-/tmp}/xlskit-corpus}
fetch() {  # repository, folder in it, name
    [ -d "$corpus/$3" ] && return
    git clone --quiet --depth 1 --filter=blob:none --sparse "https://github.com/$1" "$corpus/$3"
    git -C "$corpus/$3" sparse-checkout set "$2"
}
mkdir -p "$corpus"
fetch apache/poi test-data/spreadsheet apache_poi
fetch tafia/calamine tests tafia_calamine
fetch qax-os/excelize test qax-os_excelize
(cd "$here" && swift build -c release)
# The workbooks are other people's files: read with Python's isolated mode, not run from their folder.
python3 -I "$here/drive.py" "$corpus" "$corpus/report.json"

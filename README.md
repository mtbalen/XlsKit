# XlsKit

Excel workbooks (.xlsx) read in Swift, with no outside libraries: the zip, SpreadsheetML, shared strings and styles,
and each cell's value shown as Excel shows it. DocxKit's and MsgKit's sibling.

- **Reads** the sheets in tab order (hidden and very hidden ones marked, chart sheets told apart), each cell's
  value (number, text, true or false, error) with the formula Excel last worked it out from, shared formulas written
  out for each cell of their block with references moved as Excel moves them, array formulas and data tables with the
  block they cover, rich text in runs with their fonts, defined names (print areas and the rest), merged cells, column
  widths and row heights, hidden rows and columns, outline levels, frozen panes, tab colours, hyperlinks (web
  addresses and places in the workbook), notes and threaded comments with their replies, authors and dates, and
  tables with their columns.
- **Styles**: number formats, fonts, fills, borders, alignment and protection, by the index a cell gives. Colours come
  as Excel writes them (RGB, theme with tint, palette index) and as RGB (`workbook.rgb(color)`), the theme's from its
  colour scheme.
- **Shows values as Excel does**: `sheet.text(of: cell)` applies the cell's number format: thousands separators,
  decimals rounded as Excel rounds them (2.675 to two places is 2.68), percentages, scientific, fractions (`# ?/?`),
  sections for negatives, zero and text, conditions (`[<1000]`), currency symbols (`[$€-407]`), literal text,
  dates and times in every part (`dddd d mmmm yyyy`, `h:mm AM/PM`, `[h]:mm:ss`, `mm:ss.0`), the 1900 and 1904
  date systems, and Excel's 29 February 1900. **Checked against Excel itself**: 9,654 values in custom, built-in and
  General formats, each the same as Excel shows it (see below). `sheet.grid()` gives a block's text in rows and
  columns, and `sheet.csv()` the sheet as Excel saves CSV.
- **Shows what follows the computer as you choose**: Excel shows some built-in formats (the short date, times,
  currency) and the system long date and time (`[$-F800]`, `[$-F400]`) as the computer is set up, and General in as
  many characters as its column holds. `XlsDisplayOptions` says how: `.unitedStates` (the default) and
  `.unitedKingdom` (15/03/2023, £, 18:00) are given, as Excel shows them.
- **Dates**: `sheet.date(of: cell)` gives a cell shown as a date as a `Date` (in UTC: Excel's dates have no zone);
  `XlsNumberFormat.date(fromSerial:)` and `serial(from:)` convert either way.
- **Reads only what's wanted.** With `sheets: .onDemand` the workbook, its strings and styles are read first, and each
  sheet's cells only when `loaded()` asks for them.
- **Keeps the file as it was.** Reading changes nothing. The zip can be written again with some parts replaced and
  every other part copied byte for byte (`workbook.zip.rewritten(replacing:)`), as DocxKit does.

Foundation only (no AppKit): macOS 13 or later, iOS 16 or later.

## Using it

```swift
// Package.swift
.package(url: "https://github.com/mtbalen/XlsKit", from: "0.1.0")
```

```swift
import XlsKit

let workbook = try XlsReader.read(url)
for sheet in workbook.sheets where sheet.state == .visible {
    print(sheet.name, sheet.usedRange?.description ?? "empty")
}

let sheet = workbook.sheets[workbook.activeSheet]
if let cell = sheet["B7"] {
    print(cell.value)                          // .number(45000.75)
    print(sheet.text(of: cell))                // "15 Mar 2023 6:00 PM", as its format shows it
    print(cell.formula?.text ?? "no formula")  // "SUM(B2:B6)"
    print(sheet.date(of: cell) ?? "not a date")
}

// Every row, as text, the UK's short date for built-in format 14.
for line in sheet.grid(options: .unitedKingdom) { print(line.joined(separator: "\t")) }
try sheet.csv().write(to: csvURL, atomically: true, encoding: .utf8)

for comment in sheet.comments {
    print(comment.reference, comment.author ?? "?", comment.text, comment.replies.count, "replies")
}

// A large workbook: names now, cells when wanted.
let book = try XlsReader.read(url, sheets: .onDemand)
let costs = try book.sheet(named: "Costs")?.loaded()
```

A cell's `value` is what the file holds: for a formula, the result Excel last saved (XlsKit doesn't calculate).
A file that isn't a workbook, or is too damaged to read, throws `XlsError.unreadable` with the reason in plain words.

## Safety

A .xlsx comes from anywhere, so it's read with care. The zip is read as DocxKit reads it: names that would leave the
package are refused, a member claiming to be huge isn't unpacked, all that's unpacked in one reading is held to 512 MB,
and each member's checksum is checked. The XML is read by a small scanner of XlsKit's own, not a tree, so a part
nested however deep can't exhaust the stack; a DOCTYPE is refused, so there are no entities but XML's own. Cell
references off Excel's sheet (past row 1,048,576 or column XFD), string and style indexes that point nowhere, and
format codes past any Excel allows are passed over or cut short. The tests include workbooks whose parts are damaged
at random, and format codes made at random.

## Checked against Excel

`Tests/XlsKitTests/Fixtures/ExcelFormats.json` is Excel's own answer: Excel for the Mac opened a workbook of 52 values
(dates, times, small, huge, negative, rounding cases, text) in 140 custom formats, the 50 built-in ones, and General
at seven column widths, and gave each cell's text through AppleScript. `scripts/format-oracle/run.sh` asks again
(the cases are in `scripts/format-oracle/cases.py`): on another Excel, or another language and region, it writes
that Excel's answer in place of this one. Every case is compared, and all 9,654 come out the same, but for these,
left out with their reasons:

- Fills (`* `, `*-`) repeat a character across the column, which text without a column doesn't have (312 custom
  cases and the four accounting built-ins).
- General's minus sign in a column narrower than General's 11 characters: it's narrower than a digit, so whether it
  takes a digit's place goes by the pixel.

Some of what Excel does that the standard doesn't say, found this way: a negative number that rounds to nothing loses
its sign (`0.00`), but a mixed fraction keeps it (`-0    `); fractions are the last convergent that fits, not the
closest (π in `??/??` is 22/7); the exponent is a multiple of the placeholders before the point (`01.23E+6` in
`00.00E+0`); a format of one elapsed unit (`[s]`) counts negative and huge values too; built-in 47 is `mm:ss.0`, and
39 and 40 have a space before their `;`, as 37 and 38 do; a section of only a colour or condition shows General.

## Notes on Excel's files

- Shared formulas are stored once, in the first cell of their block; every other cell has only the block's number.
  Each is written out here as Excel shows it in that cell, its relative references moved (`A1*$B$1` three rows down
  is `A4*$B$1`). Text in quotes, sheet names and structured references (`Table1[Amount]`) are left as they are.
- Built-in number formats (ids below 50) are Excel's whatever a file lists for them, as Excel takes them.
- Excel writes a note beside each threaded comment, for versions without threads. Where a cell has a thread, the
  thread is its comment and the note is left out.
- A theme colour's tint is applied in HLS, as Excel describes it. Excel's own swatches don't all come out of one
  formula, so a tinted colour may be up to two units from Excel's in a channel. Greys come out exact.

## Not yet

Older `.xls` files (BIFF; MsgKit's `CompoundFile` opens their container), `.xlsb`, and workbooks protected with a
password (encrypted); calculating formulas; conditional formatting, data validation, charts, pictures, pivot tables
and sheet protection read into the model (they stay in the file); a layout for showing a sheet (an `NSAttributedString`
or HTML table, as DocxKit lays out documents); writing cells.

## Tests

```sh
swift test
```

The tests make their workbooks in code (`Tests/XlsKitTests/Fixtures.swift`), plus two real files: one written by Excel for the Mac, one by openpyxl.
Swift Testing, not XCTest.

## Licence

MIT: see `LICENSE`.

# XlsKit

Excel workbooks (.xlsx) read in Swift, with no outside libraries: the zip, SpreadsheetML, shared strings and styles,
and each cell's value shown as Excel shows it, and a sheet laid out and drawn as Excel draws it. DocxKit's and
MsgKit's sibling.

![A cost report laid out by XlsKit: a merged title on a navy fill, accounting figures with the pound sign at the left, negatives in red, borders, a comment's red corner, rich text and wrapped text](docs/screenshot.png)

*`docs/Example.xlsx` laid out by `XlsLayout` and drawn as a PNG, with row and column headings. Laid beside Excel's
own window it's the same, down to B2: its date is too wide for its column, so Excel shows "####", and so does
XlsKit.*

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
- **Lays out a sheet as Excel draws it**: `XlsLayout` gives columns and rows sized as Excel for the Mac sizes them
  (rows fitted to their text as it fits them when it opens a file), each cell's box (a merged block's whole box), its
  text in its fonts, aligned, indented, wrapped, turned, stacked or shrunk as its style says, text spilling over empty
  cells beside it and stopping at the next value, numbers too wide shown as "####", General showing fewer digits in
  a narrow column, a format's fill spreading (`£` at the left, the figure at the right), its colour (`[Red]`), fills,
  borders in every style (diagonals too), gridlines where Excel draws them, and a comment's red corner. **Checked
  against Excel itself**: every column, row and cell's text the same as Excel's in 24 workbooks, and 97% of the words
  in its pictures of them drawn to the point where Excel draws them (see below). `excel: .windows` lays out as
  Excel for Windows sizes things instead. Draw it into any `CGContext` (`draw(in:)`), as a PNG (`png()`), a PDF
  (`pdf()`, its text kept as text), or as HTML (`html()`) whose text can be selected and copied; `reference(at:)`
  finds the cell under a point.
- **Reads only what's wanted.** With `sheets: .onDemand` the workbook, its strings and styles are read first, and each
  sheet's cells only when `loaded()` asks for them; `forEachRow` streams a sheet's rows without keeping them, and
  stops when told, so the first rows of a sheet of a million cost only those rows.
- **Keeps the file as it was.** Reading changes nothing. The zip can be written again with some parts replaced and
  every other part copied byte for byte (`workbook.zip.rewritten(replacing:)`), as DocxKit does.

Foundation, with CoreGraphics, CoreText and ImageIO for the layout (no AppKit or UIKit): macOS 13 or later, iOS 16
or later.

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

// Drawn as Excel draws it: a picture, a page, or into a view's context.
let layout = try XlsLayout(sheet, options: .unitedKingdom, headings: true)
try layout.png()?.write(to: pngURL)
try layout.html().write(to: htmlURL, atomically: true, encoding: .utf8)
layout.draw(in: context, flipped: true)    // UIKit's context, or a flipped NSView's
layout.draw(in: context, flipped: true, rect: dirtyRect)   // only the part a view shows

// A large workbook: names now, cells when wanted.
let book = try XlsReader.read(url, sheets: .onDemand)
let costs = try book.sheet(named: "Costs")?.loaded()
// Or its rows one at a time, without keeping them: return false to stop.
var kept = 0
try book.sheets[0].forEachRow { row in
    for cell in row.cells { print(book.sheets[0].text(of: cell)) }
    kept += 1
    return kept < 100
}
```

A cell's `value` is what the file holds: for a formula, the result Excel last saved (XlsKit doesn't calculate).
A file that isn't a workbook, or is too damaged to read, throws `XlsError.unreadable` with the reason in plain words
(an encrypted workbook and an older .xls are told apart).

## Safety

A .xlsx comes from anywhere, so it's read with care. The zip is read as DocxKit reads it: names that would leave the
package are refused, a member claiming to be huge isn't unpacked, all that's unpacked in one reading is held to 512 MB,
each member's checksum is checked, and its own header must name it as the directory does. Shared strings count
against that limit each time a cell repeats them, and `grid()` and `csv()` refuse a used range of more than ten
million cells (`XlsError.tooLarge`) rather than write it out. The XML is read by a small scanner of XlsKit's own,
not a tree, so a part nested however deep can't exhaust the stack; a DOCTYPE is refused, so there are no entities but
XML's own. Cell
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

### Layout

`Tests/XlsKitTests/Fixtures/ExcelLayout.json` is Excel's answer for layout: Excel for the Mac opened 26 workbooks
(`Fixtures/Layout/`: column widths, row heights, 56 faces, sizes from 6 to 72 points in Calibri, Aptos Narrow, Arial,
Times New Roman and others, alignment, spilling, fonts, fills, borders, merges and formats, turned text at 17 angles
in six alignments and three fonts, and "#"s for 14 formats in 10 widths) and gave each column's and row's size and
place, and each cell's text as shown; for seven of them it drew each sheet as a PDF (Copy Picture).
`scripts/layout-oracle/run.sh` asks again, one workbook at a time in the background. Every column, row and cell is
the same as Excel's, the picture test finds 2,152 of the pictures' 2,177 words drawn to a tenth of a point where
Excel drew them (the rest are where pdftotext runs narrow columns' words together), and 270 of 306 turned runs of
text start exactly where Excel's do, the rest top- or middle-aligned and a point or two off.

What Excel for the Mac does, found this way:

- A pixel is a point. A column's digit is the Normal font's "0", rounded to a point; a width of w characters is
  `trunc((256w + trunc(128/digit)) / 256 × digit)` points, and a column without one about 10.7 digits (65 points
  for Calibri 11).
- Rows that don't set their height are fitted when the file opens: each line `round(k × size + 1)` points for the
  face's own k (Calibri 1.269, Arial 1.212, Times 1.216), never less than the Normal font's, a wrapped line a point
  more; a superscript or subscript two points more, both three, an accounting underline three.
- Every glyph advances a whole point, with no kerning or ligatures. Text starts a quarter of its digit (rounded up)
  from the left edge, ends 3 points from the right, and sits on a baseline its row's deepest descent (rounded) and a
  point above the bottom. Centring rounds half a point up.
- General shows one character fewer than its column's width in characters, at most 10 in a column of the default
  width, and fills its cell with "#" if what it shows still doesn't fit; "####" is as many as fit with 5 points to
  spare (3 where the digit is under 5), centred.
- A row's height is fitted to wrapped text 8 points narrower than the column, but the text is wrapped within the
  insets, so a row can have a line more than it shows.
- Lines are bands of whole points: thin in the point before the edge, medium in the two, thick in two before and one
  after; dashes run from the sheet's corner. Gridlines are #D4D4D4.
- Superscript and subscript are drawn at two-thirds of the size, rounded, and raised or dropped by about 0.45 and
  0.18 of it (measured at 11 points).
- A format's `_x` is as wide as x and its `?` as wide as a digit; a fill reaches the right inset. Excel's own text of
  such a cell counts its fill of spaces differently from how it draws it; the pictures are taken as right.
- In "####", each place where the format pads (`_x`) is left blank, a "#" wide, though Excel's text has a "#" there.
  General counts a minus sign among a column's characters, unless that leaves nothing but "#"; its "#"s have no sign.
- A number wider than its cell's room, but not "#"s (a digit in a column narrower than one), is centred, its end no
  further right than the cell's. Text is clipped at the gridline on its right, and spills only if it would reach it.
- Turned text: its line's box (ascent and descent rounded) is turned, and the corner where the line starts at its
  ascent is put on a whole point. The turned box is `round(L·sin + W·cos + H·sin)` wide (L the left inset, W the
  line, H its height); bottom-aligned, its corner is `h − 1 − round(L·sin) − round(H·cos)` down, less `round(W·sin)`
  when it falls; it starts at the left inset when it rises (or reads straight down), and against the right inset
  when it falls or reads straight up; General puts it on the side its foot is on.
- slantDashDot is parallelograms: 9- and 3-point dashes 3 apart, each slanting two points over its two-point band,
  filled and outlined.

## Checked against other people's files

`scripts/corpus/run.sh` fetches the test workbooks of Apache POI, calamine and excelize (474 files, many of them
written to break readers: fuzzed, bombs, odd writers) and reads each with XlsKit and with openpyxl, comparing every
cell's value and formula, the sheets, and the merges, and writing each workbook again to check it comes out byte for
byte. Nothing crashes or hangs. 397 come out the same as openpyxl reads them, and each of the rest was looked at:

- 34 are refused, each for what it is: encrypted, damaged or cut short, XML bombs (a DTD), a part named twice, a
  member whose own header names another part, unpacking to far more than a workbook could, no sheets. openpyxl
  refuses all but five, each a test that a reader should refuse: POI's two of a part named twice (once differing
  only in case), POI's strings bomb, calamine's header naming another part, and excelize's workbook of no sheets.
- 27 differ, where openpyxl is the one that's wrong or reads less: it doesn't read strict OOXML files or Excel 2007's
  beta format, leaves `_x000D_` (a carriage return) as it is, drops a formula's result when it's empty text, loses
  a time's last digits through `datetime`, and moves shared formulas' spaces and line breaks.
- 16 are read by XlsKit and refused by openpyxl (a cell whose reference is only `B` is placed after the last, as
  POI places it).

What it found, and XlsKit now does: part names with `\` for `/` and in any case (`Sheet1.xml` with
`sheet1.xml.rels`), as a package's names are compared; a workbook whose package relationships are damaged is found
where it always is; a time alone in an ISO date cell; shared strings written as Excel 2007's beta wrote them; a zip whose members lie in an order unlike its directory's is
written again as it was; shared strings that repeat one huge string into many cells count against the unpacking limit;
and `grid()` and `csv()` throw rather than write out a used range of billions of cells.

## Notes on Excel's files

- Shared formulas are stored once, in the first cell of their block; every other cell has only the block's number.
  Each is written out here as Excel shows it in that cell, its relative references moved (`A1*$B$1` three rows down
  is `A4*$B$1`). Text in quotes, sheet names and structured references (`Table1[Amount]`) are left as they are.
- Built-in number formats (ids below 50) are Excel's whatever a file lists for them, as Excel takes them.
- Excel writes a note beside each threaded comment, for versions without threads. Where a cell has a thread, the
  thread is its comment and the note is left out.
- Excel's fonts (Calibri, Aptos) come inside Office, not with macOS or iOS. A layout measures text in the fonts the
  computer has, and the font standing in for a missing one sets the column widths too (a column's width is counted
  in its font's digits), so text keeps its proportion to its columns. An app that has the fonts can register them
  (`CTFontManagerRegisterFontsForURL`); `scripts/render` does so with `--fonts`. HTML names Carlito, made to
  Calibri's measure, after Calibri.
- A theme colour's tint is applied in HLS, as Excel describes it. Excel's own swatches don't all come out of one
  formula, so a tinted colour may be up to two units from Excel's in a channel. Greys come out exact.

## Not yet

Older `.xls` files (BIFF; MsgKit's `CompoundFile` opens their container), `.xlsb`, and workbooks protected with a
password (encrypted); calculating formulas; conditional formatting, data validation, charts, pictures, pivot tables
and sheet protection read into the model (they stay in the file), and so not drawn; pattern fills drawn as patterns (a
pattern is drawn as its two colours mixed); writing cells. Top- and middle-aligned turned text can be a point or two
from Excel's, and a number in a column under a digit wide a point.

## Tests

```sh
swift test
```

The tests make their workbooks in code (`Tests/XlsKitTests/Fixtures.swift`), plus two real files: one written by
Excel for the Mac, one by openpyxl, and Excel's answers for the number formats and for layout. Swift Testing, not
XCTest. The layout tests run where Excel is installed (they register its fonts from inside it), and the picture test
where pdftotext is too (Homebrew's poppler). The oracles (`scripts/format-oracle/run.sh`,
`scripts/layout-oracle/run.sh`) need Excel; the corpus run (`scripts/corpus/run.sh`) needs git and openpyxl,
and lays out and draws every sheet too. `scripts/render` draws a sheet as PNG and HTML (`docs/screenshot.png` is
`render docs/Example.xlsx docs/screenshot.png --headings --uk --fonts "/Applications/Microsoft
Excel.app/Contents/Resources/DFonts"`), and `scripts/example/make.py` writes `docs/Example.xlsx`.

## Licence

MIT: see `LICENSE`.

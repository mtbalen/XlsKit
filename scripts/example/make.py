"""Writes docs/Example.xlsx, the workbook in the README's picture. Usage: python3 make.py OUT.xlsx (needs openpyxl)."""
import sys, datetime
from openpyxl import Workbook
from openpyxl.styles import Font, PatternFill, Border, Side, Alignment
from openpyxl.comments import Comment
from openpyxl.cell.rich_text import CellRichText, TextBlock
from openpyxl.cell.text import InlineFont

wb = Workbook()
ws = wb.active
ws.title = "Costs"
navy, pale, white = "1F3864", "DDEBF7", "FFFFFF"
thin, medium = Side(style="thin", color="8EA9DB"), Side(style="medium", color="1F3864")
money = '_-£* #,##0_-;-£* #,##0_-;_-£* "-"_-;_-@_-'

ws.merge_cells("A1:F1")
ws["A1"] = "Riverside building: costs to date"
ws["A1"].font = Font(name="Calibri", size=16, bold=True, color=white)
ws["A1"].fill = PatternFill("solid", fgColor=navy)
ws["A1"].alignment = Alignment(vertical="center", indent=1)
ws.row_dimensions[1].height = 30

ws["A2"] = "Report date"
ws["A2"].font = Font(name="Calibri", size=11, italic=True, color="595959")
ws["B2"] = datetime.datetime(2024, 3, 15)
ws["B2"].number_format = "d mmmm yyyy"
ws["B2"].alignment = Alignment(horizontal="left")

heads = ["Item", "Category", "Budget", "Actual", "Variance", "Spent"]
for i, h in enumerate(heads):
    c = ws.cell(row=4, column=i + 1, value=h)
    c.font = Font(name="Calibri", size=11, bold=True, color=navy)
    c.fill = PatternFill("solid", fgColor=pale)
    c.border = Border(bottom=medium)
    c.alignment = Alignment(horizontal="left" if i < 2 else "right")

rows = [
    ("Groundworks", "Civil", 182000, 176450),
    ("Steel frame", "Structure", 410000, 437900),
    ("Roof and cladding", "Envelope", 265000, 251300),
    ("Mechanical and electrical", "Services", 330000, 342750),
    ("Fit-out", "Interiors", 145000, 61200),
    ("Contingency", "Other", 60000, 0),
]
for r, (item, cat, budget, actual) in enumerate(rows, start=5):
    ws.cell(row=r, column=1, value=item)
    ws.cell(row=r, column=2, value=cat).font = Font(name="Calibri", size=11, color="595959")
    ws.cell(row=r, column=3, value=budget).number_format = money
    ws.cell(row=r, column=4, value=actual).number_format = money
    v = ws.cell(row=r, column=5, value=budget - actual)
    v.number_format = '#,##0;[Red]-#,##0'
    p = ws.cell(row=r, column=6, value=actual / budget)
    p.number_format = "0.0%"
    for col in range(1, 7):
        ws.cell(row=r, column=col).border = Border(bottom=thin)

total = len(rows) + 5
ws.cell(row=total, column=1, value="Total").font = Font(name="Calibri", size=11, bold=True)
tb, ta = sum(r[2] for r in rows), sum(r[3] for r in rows)
for col, value, fmt in [(3, tb, money), (4, ta, money), (5, tb - ta, '#,##0;[Red]-#,##0'), (6, ta / tb, "0.0%")]:
    c = ws.cell(row=total, column=col, value=value)
    c.number_format = fmt
    c.font = Font(name="Calibri", size=11, bold=True)
for col in range(1, 7):
    ws.cell(row=total, column=col).border = Border(top=Side(style="thin"), bottom=Side(style="double"))

ws.cell(row=total + 2, column=1, value=CellRichText(
    "Status: ", TextBlock(InlineFont(b=True, color="C00000"), "steel over budget"), "; the rest within it."))
ws.cell(row=total + 3, column=1, value="Fit-out starts in April, so most of its budget is still to come; contingency hasn't been drawn on.")
ws.cell(row=total + 3, column=1).alignment = Alignment(wrap_text=True, vertical="top")
ws.merge_cells(start_row=total + 3, start_column=1, end_row=total + 3, end_column=4)
ws.row_dimensions[total + 3].height = 32
ws["D6"].comment = Comment("Extra steel for the revised atrium.", "QS")

for col, width in zip("ABCDEF", [26, 12, 13, 13, 11, 9]):
    ws.column_dimensions[col].width = width
ws.freeze_panes = "A5"
wb.save(sys.argv[1])

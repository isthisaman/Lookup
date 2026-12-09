# Writes a test PDF whose links go to places PDFKit reads without their spot (LinkSpots.swift), by hand. Page 1 has
# five links to page 3: a GoTo action to a named place in the /Names tree ([page /FitH 500]), a /Dest naming another
# (written as an array there, [page /FitH 300]), an explicit [page /FitR 72 100 300 400], an explicit [page /XYZ 72 650 0]
# (PDFKit reads that itself) and an explicit [page /Fit] (no spot at all); three more pages follow. Usage: python3 make_spots_pdf.py out.pdf
import sys
out = sys.argv[1]
objs = {}
def setobj(n, s): objs[n] = s if isinstance(s, bytes) else s.encode('latin-1')
def text(x, y, s, size=11): return f"BT /F1 {size} Tf {x} {y} Td ({s}) Tj ET "

contents = [
    "".join(text(72, 700 - 20 * k, f"Link number {k + 1} goes to page three.") for k in range(5)),
    text(72, 700, "Page two, in between."),
    text(72, 690, "Top of page three.") + text(72, 490, "The FitH 500 spot is here.") + text(72, 290, "The FitH 300 spot is here.")
    + text(72, 390, "The FitR spot is here.") + text(72, 640, "The XYZ spot is here."),
] + [text(72, 700, f"Page {n}, after: so page three can be scrolled to any height.") for n in range(4, 7)]
FONT = 3
page_nums, next_num = [], 4
for content in contents:
    p, c = next_num, next_num + 1; next_num += 2
    page_nums.append(p)
    setobj(c, f"<< /Length {len(content)} >>\nstream\n{content}\nendstream")
target = page_nums[2]
places = [
    "/A << /S /GoTo /D (spot.fith500) >>",
    "/Dest (spot.fith300)",
    f"/Dest [{target} 0 R /FitR 72 100 300 400]",
    f"/Dest [{target} 0 R /XYZ 72 650 0]",
    f"/Dest [{target} 0 R /Fit]",
]
annots = []
for k, place in enumerate(places):
    n = next_num; next_num += 1
    y = 700 - 20 * k
    setobj(n, f"<< /Type /Annot /Subtype /Link /Rect [70 {y - 4} 300 {y + 12}] /Border [0 0 0] {place} >>")
    annots.append(n)
for i, p in enumerate(page_nums):
    extra = f" /Annots [{' '.join(f'{a} 0 R' for a in annots)}]" if i == 0 else ""
    setobj(p, f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 {FONT} 0 R >> >> /Contents {p + 1} 0 R{extra} >>")
setobj(2, f"<< /Type /Pages /Kids [{' '.join(f'{p} 0 R' for p in page_nums)}] /Count {len(page_nums)} >>")
setobj(FONT, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
names = next_num; next_num += 1
setobj(names, f"<< /Names [(spot.fith300) [{target} 0 R /FitH 300] (spot.fith500) << /D [{target} 0 R /FitH 500] >>] >>")
setobj(1, f"<< /Type /Catalog /Pages 2 0 R /Names << /Dests {names} 0 R >> >>")

data = bytearray(b"%PDF-1.4\n")
offsets = {}
for n in sorted(objs):
    offsets[n] = len(data)
    data += f"{n} 0 obj\n".encode() + objs[n] + b"\nendobj\n"
xref = len(data)
size = max(objs) + 1
data += f"xref\n0 {size}\n0000000000 65535 f \n".encode()
for n in range(1, size):
    data += (f"{offsets[n]:010d} 00000 n \n" if n in offsets else "0000000000 65535 f \n").encode()
data += f"trailer\n<< /Size {size} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode()
open(out, "wb").write(data)
print(f"wrote {len(contents)} pages to {out}")

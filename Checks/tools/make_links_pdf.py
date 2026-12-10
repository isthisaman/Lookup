# Writes a small test book for Lookup's own links, by hand: equations numbered at the right, references to them, a
# section, a figure and citations, a bibliography, a numbered table of contents, and one reference that already has a
# link of the PDF's own going to the wrong place (the title page: Lookup sends it to the equation instead), then
# twelve pages that each cite an equation and an entry.
# Usage: python3 make_links_pdf.py out.pdf
import sys
out = sys.argv[1]
objs = {}
def setobj(n, s): objs[n] = s if isinstance(s, bytes) else s.encode('latin-1')
def esc(t): return t.replace('\\', '\\\\').replace('(', '\\(').replace(')', '\\)')
def text(x, y, s, size=11): return f"BT /F1 {size} Tf {x} {y} Td ({esc(s)}) Tj ET "

pages = [
    # 0: a title page
    text(72, 700, "A Test Book", 24),
    # 1: chapter 1 with two numbered equations
    text(72, 720, "1 Introduction", 18) + text(72, 680, "Some text before the equations.")
    + text(72, 640, "1.1 Equations", 14)
    + text(200, 600, "E = mc2") + text(480, 600, "(1.1)")
    + text(200, 560, "F = ma") + text(480, 560, "(1.2)")
    + text(72, 520, "Some text after them."),
    # 2: the references
    text(72, 700, "As (1.1) shows, and by Eq. (1.2), see Section 1.1 and Figure 2.1.")
    + text(72, 680, "Known results [1] and [2, 3] agree; the interval x = [1, 2] does not.")
    + text(72, 660, "Here (1.1) has a link of its own."),
    # 3: chapter 2 with a figure (a box, no text) and its caption
    text(72, 720, "2 Figures", 18) + "0.5 g 150 460 300 180 re f 0 g " + text(72, 430, "Figure 2.1: A box.")
    + text(72, 400, "Text after the figure."),
    # 4: the bibliography
    text(72, 720, "References", 18) + text(72, 690, "[1] A. Author, A paper (1990).")
    + text(72, 670, "[2] B. Author, Another paper (1991).") + text(72, 650, "[3] C. Author, A third paper (1992)."),
] + [
    # 5–16: more pages, each citing an equation and an entry (links far from the page in view aren't on their pages)
    text(72, 700, f"Page {n}: as the first chapter showed, see (1.1) and the paper [1].")
    + text(72, 680, "More words on this page, so that it counts as a page with text of its own.") for n in range(6, 18)
]
FONT, OUTROOT = 3, 4
next_num = 5
page_nums = []
for i, content in enumerate(pages):
    p, c = next_num, next_num + 1; next_num += 2
    page_nums.append(p)
    setobj(c, f"<< /Length {len(content)} >>\nstream\n{content}\nendstream")
annot = next_num; next_num += 1
for i, p in enumerate(page_nums):
    extra = f" /Annots [{annot} 0 R]" if i == 2 else ""
    setobj(p, f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 {FONT} 0 R >> >> /Contents {p + 1} 0 R{extra} >>")
# The PDF's own link over the third line of page 2 (to the title page, so it's told apart from Lookup's).
setobj(annot, f"<< /Type /Annot /Subtype /Link /Rect [70 655 400 672] /Border [0 0 0] /Dest [{page_nums[0]} 0 R /XYZ 0 792 0] >>")
setobj(2, f"<< /Type /Pages /Kids [{' '.join(f'{p} 0 R' for p in page_nums)}] /Count {len(pages)} >>")
setobj(FONT, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")

outline = [("1 Introduction", 1, 740), ("1.1 Equations", 1, 660), ("2 Figures", 3, 740), ("References", 4, 740)]
items = list(range(next_num, next_num + len(outline))); next_num += len(outline)
for k, (title, page, y) in enumerate(outline):
    d = [f"/Title ({esc(title)})", f"/Parent {OUTROOT} 0 R", f"/Dest [{page_nums[page]} 0 R /XYZ 0 {y} 0]"]
    if k > 0: d.append(f"/Prev {items[k-1]} 0 R")
    if k < len(outline) - 1: d.append(f"/Next {items[k+1]} 0 R")
    setobj(items[k], "<< " + " ".join(d) + " >>")
setobj(OUTROOT, f"<< /Type /Outlines /First {items[0]} 0 R /Last {items[-1]} 0 R /Count {len(outline)} >>")
setobj(1, f"<< /Type /Catalog /Pages 2 0 R /Outlines {OUTROOT} 0 R >>")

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
print(f"wrote {len(pages)} pages to {out}")

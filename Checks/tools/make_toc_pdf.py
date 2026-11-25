# Writes a plain PDF (Helvetica text) with an outline, by hand.
# Usage: python3 make_toc_pdf.py out.pdf pages [big] [labels]
#   big: a long outline (a chapter per page, 50 sections each)
#   labels: printed page numbers like a book: the first 4 pages are i–iv, then 1, 2, 3…
import sys
out, pages = sys.argv[1], int(sys.argv[2]); big = "big" in sys.argv[3:]; labels = "labels" in sys.argv[3:]
objs = {}   # num -> bytes
def setobj(n, s): objs[n] = s if isinstance(s, bytes) else s.encode('latin-1')
def esc(t): return t.replace('\\', '\\\\').replace('(', '\\(').replace(')', '\\)')
# 1 catalog, 2 pages, 3 font, 4 outlines root, then pages/contents, then outline items
FONT, OUTROOT = 3, 4
next_num = 5
page_nums = []
for i in range(pages):
    p, c = next_num, next_num + 1; next_num += 2
    text = (f"BT /F1 28 Tf 72 720 Td (Page {i+1}) Tj ET "
            f"BT /F1 18 Tf 72 400 Td (Section heading at y=400 on page {i+1}) Tj ET "
            + "".join(f"BT /F1 11 Tf 72 {680 - 16*k} Td (Line {k+1}: the quick brown fox jumps over the lazy dog.) Tj ET " for k in range(14)))
    setobj(c, f"<< /Length {len(text)} >>\nstream\n{text}\nendstream")
    setobj(p, f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 {FONT} 0 R >> >> /Contents {c} 0 R >>")
    page_nums.append(p)
setobj(2, f"<< /Type /Pages /Kids [{' '.join(f'{p} 0 R' for p in page_nums)}] /Count {pages} >>")
setobj(FONT, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")

# Outline tree: nodes are (title, page, y, open, children)
def N(title, page, y=792, open_=False, kids=()): return [title, page, y, open_, list(kids)]
if big:
    tree = [N(f"Chapter {p+1}", p, 792, False, [N(f"Section {p+1}.{s+1}", p, 780 - 15*s) for s in range(50)]) for p in range(pages)]
else:
    tree = [N("Preface", 0)]
    for part in range(3):
        first = 2 + part * 18
        chapters = []
        for c in range(3):
            page = first + c * 6
            kids = [N("Section A (heading low on the page)", page, 400), N("Section B", page + 2), N("Section C", page + 2, 400)] if c == 1 else []
            chapters.append(N(f"Chapter {part*3 + c + 1}", page, 792, False, kids))
        tree.append(N(f"Part {part+1}: A rather long part title that will need truncating in the panel", first, 792, part == 0, chapters))
    tree.append(N("Index\nwith  extra   whitespace", pages - 1))

def assign(nodes):
    global next_num
    for n in nodes:
        n.append(next_num); next_num += 1
        assign(n[4])
assign(tree)
def visible_count(nodes):   # PDF /Count: number of visible descendants when open
    total = 0
    for n in nodes:
        total += 1
        if n[3]: total += visible_count(n[4])
    return total
def emit(nodes, parent):
    for i, n in enumerate(nodes):
        title, page, y, open_, kids, num = n
        d = [f"/Title ({esc(title)})", f"/Parent {parent} 0 R", f"/Dest [{page_nums[page]} 0 R /XYZ 0 {y} 0]"]
        if i > 0: d.append(f"/Prev {nodes[i-1][5]} 0 R")
        if i < len(nodes) - 1: d.append(f"/Next {nodes[i+1][5]} 0 R")
        if kids:
            cnt = visible_count(kids)
            d += [f"/First {kids[0][5]} 0 R", f"/Last {kids[-1][5]} 0 R", f"/Count {cnt if open_ else -cnt}"]
        setobj(num, "<< " + " ".join(d) + " >>")
        emit(kids, num)
emit(tree, OUTROOT)
setobj(OUTROOT, f"<< /Type /Outlines /First {tree[0][5]} 0 R /Last {tree[-1][5]} 0 R /Count {visible_count(tree)} >>")
page_labels = " /PageLabels << /Nums [0 << /S /r >> 4 << /S /D >>] >>" if labels else ""
setobj(1, f"<< /Type /Catalog /Pages 2 0 R /Outlines {OUTROOT} 0 R /PageMode /UseOutlines{page_labels} >>")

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
print(f"wrote {out} ({pages} pages)")

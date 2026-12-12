# Writes a test book for the table of contents Lookup makes from a printed Contents page, by hand: front matter in
# roman page numbers (page labels), a two-page printed Contents (dot leaders, a Part row, a wrapped title, an
# unnumbered row, a running head on its second page), a List of Figures right after it (not more Contents), body pages
# whose headings come in bigger type, and a running head repeating a section's title above its page.
# Usage: python3 make_contents_pdf.py out.pdf [own|plain|headings [own]]
#   own: the PDF also has its own table of contents: chapters only, chapter 2 one page early, chapter 3 titled with junk;
#        and a link of its own on the Contents row "1 Introduction".
#   plain: no page labels (the Preface's roman page must be found), "Preface page v", and rows whose words ran
#          together as PDFKit reads a condensed font's ("PartI Basics", "3 Resultsofthebook"), the book's words in its text;
#          a wide last page, so the document is wider than its other pages.
#   headings: a paper with no printed Contents page, for the table of contents Lookup makes from its headings: a title
#          and authors over its abstract (not entries), numbered sections in larger type, running heads, a "Section 1.1"
#          reference and References; with own, the PDF also has a table of contents of its own (Lookup leaves it alone).
import sys
out = sys.argv[1]; own = "own" in sys.argv[2:]; plain = "plain" in sys.argv[2:]; paper = "headings" in sys.argv[2:]
objs = {}
def setobj(n, s): objs[n] = s if isinstance(s, bytes) else s.encode('latin-1')
def esc(t): return t.replace('\\', '\\\\').replace('(', '\\(').replace(')', '\\)')
def text(x, y, s, size=11): return f"BT /F1 {size} Tf {x} {y} Td ({esc(s)}) Tj ET "
body = "".join(text(72, 300 - 14 * k, "Ordinary text of the page, long enough to count as a page with words.") for k in range(4))
if plain: body += text(72, 230, "The results of the book are shown in the basics part.")

def row(x, y, title, page):
    return text(x, y, title) + (text(500, y, page) if page else "")
def paragraph(y, lines, size=11, x=72):
    return "".join(text(x, y - 14 * k, "Ordinary text of a paragraph that runs on across the whole line of the page.", size) for k in range(lines))
pages = {}
if paper:
    head = text(72, 760, "A Test Paper on Headings", 8)
    pages[0] = (text(150, 700, "A Test Paper on Headings", 22) + text(200, 670, "An Author and Another", 12)
                + paragraph(630, 5, 10) + text(72, 520, "1 Introduction", 16) + paragraph(490, 10))
    pages[1] = head + paragraph(720, 8) + text(72, 600, "1.1 Background", 13) + paragraph(570, 12)
    pages[2] = (head + text(72, 700, "2 Methods", 16) + paragraph(670, 8) + text(72, 540, "2.1 Setup", 13) + paragraph(510, 6)
                + text(72, 420, "As shown in Section 1.1, the setup works as it should for every case."))
    pages[3] = (head + paragraph(720, 6) + text(72, 600, "References", 16)
                + "".join(text(72, 570 - 16 * k, f"[{k + 1}] A. Author, A Journal of Things {k + 1} (1999) {k * 10 + 1}.") for k in range(8)))
pages[0] = pages[0] if paper else text(200, 600, "A Test Book", 24) + body
if not paper: pages[1] = (text(250, 720, "Contents", 18)
    + (row(72, 680, "Preface page", "v") if plain else row(72, 680, "Preface . . . . . . . . . . . . .", "v"))
    + row(60, 660, "PartI Basics" if plain else "Part I Basics", None)
    + row(72, 640, "1 Introduction . . . . . . . . .", "1")
    + row(90, 620, "1.1 Motivation", "2")
    + row(90, 600, "1.2 A rather long section title that wraps onto", None)
    + row(104, 584, "the next line", "3")
    + row(72, 560, "2 Methods", "5")
    + row(90, 540, "2.1 Tools", "6")
    + row(90, 520, "Problems", "7"))
if not paper: pages[2] = (text(72, 760, "Contents (continued)", 9)
    + row(72, 700, "3 Resultsofthebook" if plain else "3 Results", "8")
    + row(90, 680, "3.1 Numbers", "9")
    + row(72, 660, "Bibliography", "10"))
if not paper: pages[3] = text(220, 720, "List of Figures", 18) + row(72, 680, "1.1 A figure of something", "2") + row(72, 660, "2.1 Another figure", "6") + body
if not paper: pages[4] = text(72, 650, "Preface", 20) + body
headings = {5: ("1 Introduction", 20, 650), 6: ("1.1 Motivation", 14, 500), 7: ("1.2 A rather long section title that wraps onto", 14, 600),
            9: ("2 Methods", 20, 650), 10: ("2.1 Tools", 14, 400), 11: ("Problems", 14, 700),
            12: ("3 Results of the book" if plain else "3 Results", 20, 650),
            13: ("3.1 Numbers", 14, 300), 14: ("Bibliography", 20, 650)}
for index in range(5, 16) if not paper else []:
    content = text(72, 770, "1.1 Motivation" if index == 7 else "A Test Book", 8) + body   # a running head repeating a title
    if index in headings:
        title, size, y = headings[index]
        content += text(72, y, title, size)
        if index == 7: content += text(72, y - 16, "the next line", size)
    pages[index] = content
if not paper: pages[15] += text(72, 700, "As shown in Section 2.1 and in Chapter 3, the numbers agree.")   # section references
count = 4 if paper else 16
if plain:   # a wide last page (a fold-out plate): the document is then wider than the other pages
    pages[16] = text(72, 300, "A wide plate at the end of the book.") + body
    count = 17
FONT = 3
page_nums, next_num = [], 4
for index in range(count):
    p, c = next_num, next_num + 1; next_num += 2
    page_nums.append(p)
    setobj(c, f"<< /Length {len(pages[index])} >>\nstream\n{pages[index]}\nendstream")
    width = 1400 if index == 16 else 612
    setobj(p, f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 {width} 792] /Resources << /Font << /F1 {FONT} 0 R >> >> /Contents {c} 0 R >>")
if own and not paper:   # the PDF links one Contents row itself ("1 Introduction"): that row keeps its own link
    link = next_num; next_num += 1
    setobj(link, f"<< /Type /Annot /Subtype /Link /Rect [70 636 520 652] /Border [0 0 0] /Dest [{page_nums[5]} 0 R /XYZ 0 670 0] >>")
    setobj(page_nums[1], f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 {FONT} 0 R >> >> "
                         f"/Contents {page_nums[1] + 1} 0 R /Annots [{link} 0 R] >>")
setobj(2, f"<< /Type /Pages /Kids [{' '.join(f'{p} 0 R' for p in page_nums)}] /Count {count} >>")
setobj(FONT, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>")
catalog = "<< /Type /Catalog /Pages 2 0 R" + ("" if plain or paper else " /PageLabels << /Nums [0 << /S /r >> 5 << /S /D >>] >>")
if own:
    outline = ([("1 Introduction", 0, 540), ("2 Methods", 2, 720)] if paper
               else [("1 Introduction", 5, 670), ("2 Methods", 8, 792), ("CBO9780511721700.003", 12, 670)])   # ch. 2 a page early
    items = list(range(next_num, next_num + len(outline))); next_num += len(outline)
    root = next_num; next_num += 1
    for k, (title, page, y) in enumerate(outline):
        d = [f"/Title ({esc(title)})", f"/Parent {root} 0 R", f"/Dest [{page_nums[page]} 0 R /XYZ 0 {y} 0]"]
        if k > 0: d.append(f"/Prev {items[k-1]} 0 R")
        if k < len(outline) - 1: d.append(f"/Next {items[k+1]} 0 R")
        setobj(items[k], "<< " + " ".join(d) + " >>")
    setobj(root, f"<< /Type /Outlines /First {items[0]} 0 R /Last {items[-1]} 0 R /Count {len(outline)} >>")
    catalog += f" /Outlines {root} 0 R"
setobj(1, catalog + " >>")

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
print(f"wrote {count} pages to {out}")

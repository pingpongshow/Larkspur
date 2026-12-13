"""Makes documents for tests."""
def pdf(path, pages):
    out, at = b"%PDF-1.4\n", []
    def add(body):
        nonlocal out
        at.append(len(out)); out += b"%d 0 obj\n" % len(at) + body + b"\nendobj\n"
    add(b"<</Type/Catalog/Pages 2 0 R>>"); add(b"<</Type/Pages/Count %d/Kids[%s]>>" % (pages, b" ".join(b"%d 0 R" % (4 + i * 2) for i in range(pages)))); add(b"<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>")
    for i in range(pages):
        add(b"<</Type/Page/Parent 2 0 R/MediaBox[0 0 595 842]/Contents %d 0 R/Resources<</Font<</F 3 0 R>>>>>>" % (5 + i * 2))
        text = b"BT /F 48 Tf 72 700 Td (Page %d of a report) Tj ET 0.2 0.4 0.8 rg 72 400 %d 200 re f" % (i + 1, 100 + i * 100); add(b"<</Length %d>>stream\n" % len(text) + text + b"\nendstream")
    start = len(out); out += b"xref\n0 %d\n0000000000 65535 f \n" % (len(at) + 1) + b"".join(b"%010d 00000 n \n" % a for a in at) + b"trailer<</Size %d/Root 1 0 R>>\nstartxref\n%d\n%%%%EOF" % (len(at) + 1, start)
    open(path, "wb").write(out)

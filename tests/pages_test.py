#!/usr/bin/env python3
"""The reader of PDF documents by itself: what it answers, and what it must not be able to do."""
import json, os, subprocess, sys, tempfile
import cairo
EXE = "/opt/larkspur/bin/larkspur-pages"; D = tempfile.mkdtemp(); failures = 0
def check(name, ok, detail=""):
    global failures
    failures += not ok; print(f"{'PASS' if ok else 'FAIL'}  {name}  {'' if ok else detail}", flush=True)
def make(path, pages=3):
    s = cairo.PDFSurface(path, 400, 600); c = cairo.Context(s); s.set_metadata(cairo.PDF_METADATA_TITLE, "A “test”")
    for i in range(pages):
        s.set_size(400, 600 + 100 * i); c.select_font_face("Inter"); c.set_font_size(20); c.move_to(50, 100); c.show_text(f"Page {i + 1} says hello"); c.move_to(50, 140); c.show_text("second line")
        if i == 2: c.tag_begin(cairo.TAG_LINK, "uri='https://example.org/'"); c.move_to(50, 300); c.show_text("a link"); c.tag_end(cairo.TAG_LINK); 
        if i == 0: c.set_source_rgb(1, 0, 0); c.rectangle(300, 500, 50, 50); c.fill(); c.set_source_rgb(0, 0, 0)
        s.add_outline(cairo.PDF_OUTLINE_ROOT, f"Chapter {i + 1}", f"page={i + 1} pos=[0 0]", cairo.PDF_OUTLINE_FLAG_OPEN); c.show_page()
    s.finish()
class Reader:
    def __init__(self, path): self.p = subprocess.Popen([EXE, path], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
    def ask(self, *words):
        self.p.stdin.write(("\t".join(map(str, words)) + "\n").encode()); self.p.stdin.flush(); return self.take()
    def take(self):
        line = self.p.stdout.readline().split()
        return (line[0].decode(), self.p.stdout.read(int(line[1]))) if line else ("gone", b"")
A = D + "/a.pdf"; make(A); r = Reader(A)
word, data = r.ask("open", ""); info = json.loads(data); check("it opens", word == "ok" and [p["height"] for p in info["pages"]] == [600, 700, 800] and info["title"] == "A “test”", data[:300])
check("the outline", [(o["title"], o.get("page")) for o in info["outline"]] == [("Chapter 1", 0), ("Chapter 2", 1), ("Chapter 3", 2)], info["outline"])
word, data = r.ask("render", 0, 0, 2, 600, 1000, 100, 100); check("a part of a page in pixels", word == "ok" and len(data) == 40000 and data[:4] == bytes([0, 0, 255, 255]), (word, data[:8]))
word, data = r.ask("text", 1); t = json.loads(data); check("its text", t["text"].startswith("Page 2 says hello\nsecond line"), t["text"]); check("a box for each character", len(t["boxes"]) == len(t["text"]) and 45 < t["boxes"][0][0] < 55 and 80 < t["boxes"][0][1] < 100 < t["boxes"][0][3] < 115, (len(t["boxes"]), len(t["text"]), t["boxes"][:2]))
turned = r.ask("render", 0, 1, 1, 0, 0, 600, 400)[1]; i = (310 * 600 + 80) * 4; check("turned to the right", len(turned) == 960000 and turned[i:i + 4] == bytes([0, 0, 255, 255]), [turned[i:i + 4]])
links = json.loads(r.ask("links", 2)[1]); check("links", len(links) == 1 and links[0]["uri"] == "https://example.org/" and 270 < links[0]["box"][1] < 300, links)
before = r.ask("render", 1, 0, 1, 0, 0, 400, 700)[1]; check("marking", r.ask("mark", 1, "highlight", "ffd54a", ",".join(map(str, t["boxes"][0][:2] + t["boxes"][5][2:])))[0] == "ok"); after = r.ask("render", 1, 0, 1, 0, 0, 400, 700)[1]; check("it shows", before != after)
word, saved = r.ask("save"); check("saved to its end", word == "ok" and saved[:5] == b"%PDF-" and saved.rstrip().endswith(b"%%EOF")); open(D + "/b.pdf", "wb").write(saved); r2 = Reader(D + "/b.pdf"); r2.ask("open", ""); again = r2.ask("render", 1, 0, 1, 0, 0, 400, 700)[1]; check("and is there again", len(again) == len(after) and max(abs(x - y) for x, y in zip(again, after)) <= 2)
marks = json.loads(r2.ask("marks", 1)[1]); check("which marks there are", len(marks) == 1 and marks[0]["kind"] == "highlight" and marks[0]["color"] == "ffd54a" and len(marks[0]["boxes"]) == 1, marks)
b = t["boxes"][2]; check("unmarking tells what it was", json.loads(r2.ask("unmark", 1, (b[0] + b[2]) / 2, (b[1] + b[3]) / 2)[1]) == marks[0] and r2.ask("render", 1, 0, 1, 0, 0, 400, 700)[1] == before); check("only where there is one", r2.ask("unmark", 1, 5, 5)[0] == "error")
for words in (("render", 9, 0, 1, 0, 0, 10, 10), ("render", 0, 0, 1, 0, 0, 100000, 10), ("text", -1), ("what",), ("",)): check(f"refuses {words[:2]}", r.ask(*words)[0] == "error")
subprocess.run(["qpdf", "--encrypt", "secret", "owner", "256", "--modify=none", "--", A, D + "/c.pdf"], check=True); r3 = Reader(D + "/c.pdf"); check("it wants the password", r3.ask("open", "") == ("error", b"password")); check("a wrong one", r3.ask("open", "x") == ("error", b"password")); word, data = r3.ask("open", "secret"); check("the right one", word == "ok" and json.loads(data)["mayChange"] is False, data[:200])
# Damaged files: whatever comes, an answer or the end, but not waiting for ever.
import random
random.seed(4); whole = open(A, "rb").read(); bad = 0
for i in range(60):
    data = bytearray(whole)
    for _ in range(random.randint(1, 60)): data[random.randrange(len(data))] = random.randrange(256)
    open(D + "/d.pdf", "wb").write(data[:random.randint(50, len(data))] if i % 3 == 0 else data)
    try: bad += subprocess.run([EXE, D + "/d.pdf"], input=b"open\t\nrender\t0\t1\t0\t0\t400\t600\ntext\t0\n", capture_output=True, timeout=20).returncode not in (0, 1)
    except subprocess.TimeoutExpired: bad += 100
check("damaged files", bad < 100, bad); print(f"      ended early on {bad} of 60")
pid = r.p.pid; status = open(f"/proc/{pid}/status").read(); check("it is locked up", "Seccomp:\t2" in status and "NoNewPrivs:\t1" in status, status[-400:])
check("and can be", "landlock" in open("/sys/kernel/security/lsm").read())
print("ALL PASSED" if not failures else f"{failures} FAILED"); sys.exit(bool(failures))

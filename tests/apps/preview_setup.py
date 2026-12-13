"""A home folder for preview_test.py: documents and pictures of many kinds."""
import cairo, math, os, shutil, subprocess
from PIL import Image, ImageDraw
from PIL.TiffImagePlugin import IFDRational as R
H = "/tmp/preview-home"; shutil.rmtree(H, ignore_errors=True)
for name in ("Documents", "Pictures", ".config/larkspur"): os.makedirs(f"{H}/{name}")
D, P = H + "/Documents/", H + "/Pictures/"
TEXT = """Larkspurs are tall garden flowers that come in blue, purple, pink and white. They like a sunny place that is sheltered from the wind, and soil that drains well but does not dry out.
Sow the seeds in autumn or early in spring, directly where they are to grow, as the young plants do not like to be moved. Cover them lightly, for they need darkness to wake.
Give the plants a stake when they are knee high. A summer storm lays an unsupported larkspur flat within a minute, and it will not stand up again.""".split("\n")
def guide(path, pages=12):
    s = cairo.PDFSurface(path, 595, 842); c = cairo.Context(s); s.set_metadata(cairo.PDF_METADATA_TITLE, "The Larkspur Guide"); s.set_metadata(cairo.PDF_METADATA_AUTHOR, "A. Gardener")
    def wrapped(text, x, y, width, size):
        c.set_font_size(size); line = ""
        for word in text.split():
            if c.text_extents(line + " " + word).width > width: c.move_to(x, y); c.show_text(line); y += size * 1.5; line = word
            else: line = (line + " " + word).strip()
        c.move_to(x, y); c.show_text(line); return y + size * 2.2
    for i in range(pages):
        c.select_font_face("Inter", cairo.FONT_SLANT_NORMAL, cairo.FONT_WEIGHT_BOLD); c.set_source_rgb(.15, .17, .3); c.set_font_size(26); c.move_to(64, 110); c.show_text(f"Chapter {i + 1}")
        c.select_font_face("Inter"); c.set_source_rgb(.1, .1, .1); y = 160
        for text in TEXT: y = wrapped(text, 64, y, 467, 12)
        c.new_path()
        if i == 0 and pages > 5: c.tag_begin(cairo.TAG_LINK, "page=5 pos=[0 0]"); c.set_source_rgb(.1, .3, .8); c.move_to(64, y); c.show_text("Go on with chapter five"); c.tag_end(cairo.TAG_LINK); y += 30
        for k in range(24):
            a = k * math.pi / 12; c.set_source_rgba(.35 + .02 * k, .35, .85, .5); c.save(); c.translate(297, y + 130); c.rotate(a); c.scale(1, .3); c.new_path(); c.arc(60, 0, 50, 0, 7); c.restore(); c.fill()
        c.set_source_rgb(.4, .4, .4); c.set_font_size(10); c.move_to(290, 800); c.show_text(str(i + 1)); s.set_page_label(str(i + 1))
        parent = s.add_outline(cairo.PDF_OUTLINE_ROOT, f"Chapter {i + 1}", f"page={i + 1} pos=[0 0]", cairo.PDF_OUTLINE_FLAG_OPEN)
        if i % 3 == 0: s.add_outline(parent, "Sowing and Planting", f"page={i + 1} pos=[0 200]", cairo.PDF_OUTLINE_FLAG_OPEN)
        c.show_page()
    s.finish()
guide(D + "Guide.pdf"); guide("/tmp/preview-home/plain.pdf", 2)
subprocess.run(["qpdf", "--encrypt", "tulip", "owner", "256", "--", H + "/plain.pdf", D + "Protected.pdf"], check=True); os.remove(H + "/plain.pdf")
open(D + "Broken.pdf", "wb").write(b"%PDF-1.7\nthis is not one")
def scene(w, h):
    """A landscape with marks in its corners: red, green, blue and yellow, from the top left."""
    im = Image.new("RGB", (w, h)); d = ImageDraw.Draw(im)
    for y in range(h): t = y / h; d.line([(0, y), (w, y)], (int(70 + 170 * t), int(130 + 70 * t), int(220 - 60 * t)))
    d.ellipse([w * .62, h * .18, w * .62 + h * .18, h * .36], (255, 236, 170))
    for k, color in enumerate([(92, 110, 160), (64, 92, 110), (40, 66, 62)]):
        d.polygon([(0, h)] + [(x, h * (.55 + .13 * k) + math.sin(x / w * (7 + 3 * k) + k * 2) * h * .07) for x in range(0, w + 8, 8)] + [(w, h)], color)
    b = max(4, min(w, h) // 20)
    for (x, y), color in (((0, 0), (230, 30, 30)), ((w - b, 0), (30, 200, 60)), ((w - b, h - b), (40, 70, 230)), ((0, h - b), (240, 220, 30))): d.rectangle([x, y, x + b - 1, y + b - 1], color)
    return im
exif = Image.Exif(); exif[0x10f], exif[0x110], exif[0x112] = "Larkspur", "Larkspur Cam 3", 6
more = exif.get_ifd(0x8769); more[0x9003], more[0x829a], more[0x829d], more[0x8827], more[0x920a] = "2026:08:14 17:03:21", R(1, 250), R(28, 10), 200, R(35, 1)
scene(1200, 800).save(P + "Photo.jpg", exif=exif, quality=92)
scene(800, 600).save(P + "Scene.png"); scene(9000, 6000).save(P + "Huge.jpg", quality=88)
frames = [Image.new("RGB", (240, 160), c) for c in ((220, 40, 40), (40, 180, 60), (50, 80, 220))]; frames[0].save(P + "Moving.gif", save_all=True, append_images=frames[1:], duration=300, loop=0)
open(P + "Drawing.svg", "w").write('<svg xmlns="http://www.w3.org/2000/svg" width="200" height="120"><rect width="200" height="120" rx="16" fill="#eef"/><circle cx="60" cy="60" r="36" fill="#7a5cf0"/><path d="M110 90 L140 30 L170 90 Z" fill="#f0a050"/></svg>')
open(P + "Not a picture.png", "w").write("hello")

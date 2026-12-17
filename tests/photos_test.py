#!/usr/bin/env python3
"""Photos: the library by date, the viewer, corrections that keep the original, albums, films, finding and importing. SHELL_BAR=1."""
import json, math, random, colorsys
from PIL import Image, ImageDraw, ImageFilter
from PIL.TiffImagePlugin import IFDRational
from app_rig import *
app = App("Photos", "Photos", "/tmp/photos-home"); shutil.rmtree(app.home, ignore_errors=True)
P = app.home + "/Pictures"; DATA = app.home + "/.local/share"; MINE = DATA + "/larkspur/photos"; os.makedirs(P + "/Trip")
app.env.update(LANG="en_US.UTF-8", XDG_DATA_HOME=DATA, XDG_CACHE_HOME=app.home + "/.cache")
def scene(i, size=(1600, 1200), dark=1.0):
    r = random.Random(i); w, h = size; im = Image.new("RGB", size); d = ImageDraw.Draw(im); hue = r.choice([0.56, 0.6, 0.07, 0.9, 0.5, 0.13])
    c = lambda a, s, v: tuple(int(255 * x) for x in colorsys.hsv_to_rgb(a % 1, s, min(1, v * dark)))
    for y in range(h): t = y / h; d.line((0, y, w, y), fill=c(hue + 0.06 * t, 0.62 - 0.5 * t, 0.72 + 0.28 * t))
    x, y, s = r.uniform(0.2, 0.8) * w, r.uniform(0.18, 0.4) * h, h * r.uniform(0.05, 0.09); d.ellipse((x - s, y - s, x + s, y + s), fill=c(0.13, 0.25, 1))
    im = im.filter(ImageFilter.GaussianBlur(2)); d = ImageDraw.Draw(im)
    for k in range(4):
        base, a, f = h * (0.5 + 0.12 * k), h * 0.09, r.uniform(1.2, 3.2); p = [(q, base + a * math.sin(q / w * f * 6 + r.uniform(0, 1) * 0.02 + k * 2) + a * 0.4 * math.sin(q / w * f * 17 + k)) for q in range(0, w + 9, 8)]
        d.polygon(p + [(w, h), (0, h)], fill=c(hue + 0.02 * k + (0.2 if i % 3 else 0), 0.35 + 0.1 * k, 0.72 - 0.15 * k))
    return im
def photo(name, i, taken=None, camera="Larch X100", size=(1600, 1200), at=None, **more):
    im = scene(i, size, **more); e = Image.Exif()
    if taken: e[0x010f], e[0x0110] = camera.split(" ")[0], camera; e.get_ifd(0x8769)[0x9003] = taken; e.get_ifd(0x8769)[0x829d] = IFDRational(28, 10); e.get_ifd(0x8769)[0x8827] = 200
    if at: g = e.get_ifd(0x8825); g[1], g[2], g[3], g[4] = "N", (IFDRational(at[0]), IFDRational(at[1]), IFDRational(0)), "W", (IFDRational(at[2]), IFDRational(at[3]), IFDRational(0))
    im.save(f"{P}/{name}", quality=92, exif=e)
for n, (day, count) in enumerate([("2025:11:02", 3), ("2026:06:20", 6), ("2026:06:21", 4), ("2026:08:14", 7), ("2026:12:01", 5)]):
    for k in range(count): photo(f"IMG_{n}{k:02}.jpg", n * 10 + k, f"{day} {9 + k}:1{k}:00", size=(1200, 1600) if k % 4 == 3 else (1600, 1200))
photo("Trip/Dark.jpg", 77, "2026:12:02 08:00:00", "Pine P9", dark=0.4); photo("Trip/Harbour.jpg", 78, "2026:07:04 12:00:00", "Pine P9", at=(51, 30, 0, 7)); scene(55, (6000, 4000)).save(P + "/Big.jpg", quality=90); os.utime(P + "/Big.jpg", (1797000000, 1797000000))
scene(60).save(P + "/Screenshot 2026-12-03 at 10.00.00.png"); subprocess.run(["heif-enc", "-q", "80", P + "/Trip/Dark.jpg", "-o", P + "/Trip/Phone.heic"], check=True, capture_output=True)
scene(61, (1280, 720)).save("/tmp/photos-f.png"); subprocess.run(["ffmpeg", "-y", "-nostdin", "-loglevel", "error", "-loop", "1", "-i", "/tmp/photos-f.png", "-f", "lavfi", "-i", "sine=330", "-t", "6", "-vf", "zoompan=z='1+on/400':d=1:s=1280x720:fps=30", "-pix_fmt", "yuv420p", "-metadata", "creation_time=2026-12-04T10:00:00Z", P + "/Trip/Waves.mp4"], check=True)
open(P + "/broken.jpg", "wb").write(b"\xff\xd8\xff nothing"); os.utime(P + "/broken.jpg", (1700000000, 1700000000))
TOTAL = 25 + 7
def tiles(part=""): return [n for n in steady(app.nodes)(None, ("list item",)) if n.get_name().startswith(part) and "." in n.get_name()]
def side(part): return [n for n in steady(app.nodes)() if (n.get_name() or "").startswith(part) and role(n) in ("list item", "radio button", "button", "tree item") and "." not in n.get_name()][0]
def go(part): side(part).do_action(0); pump(0.6); settle()
def at(n): x, y, w, h = app.place(n); return x + w / 2, y + h / 2
def picture(name): settle(); pump(0.7); shot(name)
def mine(): pump(0.8); return json.load(open(MINE + "/albums.json"))
def known(): return {x["path"].rsplit("/", 1)[1]: x for x in json.load(open(MINE + "/library.json"))}
def size(path): return Image.open(path).size
def slide(name, part): x, y, w, h = app.place(app.nodes(name, ("slider",))[0]); click(x + w * part, y + h / 2); pump(0.4)

app.launch(); check("the window opens", wait(lambda: app.titles() == ["Library"], 12), app.titles()); check("the newest are in view", wait(lambda: tiles("Big.jpg") or tiles("Waves"), 20), app.said()); wait(lambda: os.path.exists(MINE + "/library.json"), 10); pump(2); picture("library")
k = known(); check("everything is found", len(k) == TOTAL, (len(k), sorted(k)))
check("by the camera's clock", k["IMG_300.jpg"]["taken"] == 1786698600 and k["IMG_300.jpg"]["camera"] == "Larch X100", k["IMG_300.jpg"]); check("in HEIC too", k["Phone.heic"]["isSure"] and k["Phone.heic"]["camera"] == "Pine P9", k["Phone.heic"])
check("or by the name", k["Screenshot 2026-12-03 at 10.00.00.png"]["taken"] == 1796292000, k["Screenshot 2026-12-03 at 10.00.00.png"])
[n for n in app.nodes("Months") if role(n) in ("page tab", "radio button", "tab")][0].do_action(0); pump(0.5); check("by months", wait(lambda: app.has("December 2026") or any("December" in s and "day" not in s for s in app.said())), app.said()); picture("months"); [n for n in app.nodes("All Photos") if role(n) in ("page tab", "radio button", "tab")][0].do_action(0); pump(0.5)
# One of them.
click(*at(tiles("Waves")[0])); key(e.KEY_LEFT); pump(0.2); n = tiles("Screenshot 2026")[0]; click(*at(n), times=2); check("a double click opens one", wait(lambda: app.titles() in (["Thursday, 3 December 2026"], ["Thursday, December 3, 2026"])), app.titles()); picture("photo")
key(e.KEY_LEFT); check("the arrow keys go on", wait(lambda: app.nodes("Dark.jpg", ("image",)) or app.nodes("Phone.heic", ("image",))), app.said()); key(CMD, e.KEY_I); check("with what is known of it", wait(lambda: any("ƒ/2.8" in s for s in app.said()), 6), app.said()); picture("info"); key(e.KEY_ESC); pump(0.4)
key(e.KEY_END); pump(0.8); check("the last one", wait(lambda: app.nodes("Big.jpg", ("image",))), app.said()); key(CMD, e.KEY_0); pump(2.5); picture("pixels"); key(e.KEY_ESC); pump(0.6)
key(e.KEY_LEFT); check("a film has controls", wait(lambda: app.nodes("Position", ("slider",)) and app.nodes("Play", BUTTON)), app.said()); pump(0.6); key(e.KEY_SPACE); check("and plays", wait(lambda: app.nodes("Pause", BUTTON), 4)); pump(0.6); picture("film"); key(e.KEY_SPACE); key(e.KEY_ESC); check("back to all", wait(lambda: app.titles() == ["Library"]), app.titles())
# Corrections.
key(CMD, e.KEY_MINUS); key(CMD, e.KEY_MINUS); pump(0.6); settle(); check("smaller tiles show all", len(tiles()) >= TOTAL - 3, len(tiles())); picture("smaller")
f = P + "/Trip/Dark.jpg"; before = open(f, "rb").read(); click(*at(tiles("Dark.jpg")[0])); key(CMD, e.KEY_E); check("the editor opens", wait(lambda: app.nodes("Light", ("slider",)), 8), app.said()); pump(1.5); picture("editor")
app.press("Improve by Itself"); pump(0.8); check("it improves by itself", wait(lambda: any(s.startswith("+") for s in app.said())), app.said()); slide("Warmth", 0.7)
check("light, colour and detail as on the Mac", all(app.nodes(n, ("slider",)) for n in ("Definition", "Sharpen", "Noise Reduction", "Vignette")), app.said()); slide("Vignette", 0.85); slide("Definition", 0.6); pump(1); picture("improved")
go("Filters"); check("the Mac's filters", wait(lambda: all(app.nodes(n, ("radio button",)) for n in ("Vivid Warm", "Dramatic Cool", "Silvertone", "Noir"))), app.said()); pump(0.6); app.nodes("Vivid", ("radio button",))[0].do_action(0); picture("filters"); go("Crop"); pump(0.4); slide("Straighten", 0.6); picture("straight")
app.press("Rotate Right"); pump(0.6); key(CMD, e.KEY_Z); pump(0.8); check("undo", any("1320 × 990" in s for s in app.said()), app.said()); st = app.nodes("Frame", ("image",))[0]; x, y, w, h = app.place(st); ratio = 4 / 3; aw = min(w - 56, (h - 56) * ratio); ah = aw / ratio; cx, cy = x + (w - aw) / 2, y + (h - ah) / 2
drag((cx + 2, cy + 2), (cx + aw * 0.25, cy + ah * 0.25)); pump(0.4); picture("frame"); text = [s for s in app.said() if "pixels" in s]; app.press("Done"); check("it is written", wait(lambda: not app.nodes("Done", BUTTON), 10)); pump(0.5); picture("done")
m = mine(); edit = m["edits"][f]; check("with the original kept", open(f"{MINE}/originals/{edit['original']}", "rb").read() == before); check("in the size that was said", "%d × %d" % size(f) in text[0], (text, size(f)))
check("with the camera's notes", Image.open(f).getexif().get(0x0110) == "Pine P9"); check("in its place", known()["Dark.jpg"]["taken"] == k["Dark.jpg"]["taken"])
key(CMD, e.KEY_E); wait(lambda: app.nodes("Light", ("slider",)), 8); pump(0.8); app.press("Back to the Original"); pump(0.3); app.press("Done"); check("and can be taken back", wait(lambda: open(f, "rb").read() == before, 8)); check("without a trace", wait(lambda: f not in mine()["edits"], 4) and not os.listdir(MINE + "/originals"), os.listdir(MINE + "/originals"))
key(e.KEY_ESC); pump(0.5); f = P + "/IMG_400.jpg"; s = os.path.getsize(f); click(*at(tiles("IMG_400")[0])); key(CMD, e.KEY_R); check("turning keeps every pixel", wait(lambda: Image.open(f).getexif().get(0x0112) == 8, 6) and abs(os.path.getsize(f) - s) < 200, (s, os.path.getsize(f)))
click(*at(tiles("Phone")[0])); key(CMD, e.KEY_R); check("HEIC becomes JPEG", wait(lambda: os.path.exists(P + "/Trip/Phone.jpg") and not os.path.exists(P + "/Trip/Phone.heic"), 8), os.listdir(P + "/Trip")); pump(0.5); check("turned", size(P + "/Trip/Phone.jpg") == (1200, 1600), size(P + "/Trip/Phone.jpg"))
click(*at(tiles("Phone")[0])); right_click(); app.pick("Back to the Original…"); wait(lambda: app.nodes("Back to the Original", BUTTON)); app.press("Back to the Original"); check("and HEIC again", wait(lambda: os.path.exists(P + "/Trip/Phone.heic") and not os.path.exists(P + "/Trip/Phone.jpg"), 8), os.listdir(P + "/Trip"))
# Albums and favourites.
click(*at(tiles("IMG_401")[0])); move(*at(tiles("IMG_403")[0])); ui = key; press_shift = [click(*at(tiles("IMG_403")[0]))]; key(CMD, e.KEY_N); wait(lambda: app.has("New Album")); pump(0.4); type_text("Summer"); key(e.KEY_ENTER); check("an album is made", wait(lambda: app.titles() == ["Summer"]), app.titles())
go("Library"); target = side("Summer"); [(drag(at(tiles(n)[0]), at(target)), pump(0.5)) for n in ("IMG_401", "IMG_402", "Waves")]; check("photos can be dragged there", wait(lambda: len(mine()["albums"][0]["photos"]) == 3, 5), mine()["albums"]); go("Summer"); picture("album")
click(*at(tiles("IMG_402")[0])); key(CMD, e.KEY_DOT); check("a favourite", wait(lambda: mine()["loved"] == [P + "/IMG_402.jpg"], 4), mine()["loved"]); key(e.KEY_BACKSPACE); check("Delete only takes it out of the album", wait(lambda: len(mine()["albums"][0]["photos"]) == 2, 4) and os.path.exists(P + "/IMG_402.jpg"))
go("Library"); key(CMD, e.KEY_F); type_text("june larch"); check("found by month and camera", wait(lambda: len(tiles()) == 10), [t.get_name() for t in tiles()]); picture("search"); key(e.KEY_ESC); pump(0.5)
# Files that come, move and go.
os.rename(P + "/IMG_402.jpg", P + "/Trip/Renamed.jpg"); check("a moved photo stays a favourite", wait(lambda: mine()["loved"] == [P + "/Trip/Renamed.jpg"], 10), mine()["loved"])
os.makedirs("/tmp/photos-card/DCIM", exist_ok=True); scene(90).save("/tmp/photos-card/DCIM/NEW_1.jpg"); app.launch("/tmp/photos-card/DCIM/NEW_1.jpg"); check("a file that is opened joins", wait(lambda: app.nodes("NEW_1.jpg", ("image",)), 12) and os.path.exists(P + "/NEW_1.jpg"), app.said()); key(e.KEY_ESC); pump(0.5)
click(*at(tiles("NEW_1")[0])); key(e.KEY_BACKSPACE); check("deleting asks", wait(lambda: app.has("Move “NEW_1.jpg” to the Trash?")), app.said()); app.press("Move to Trash"); check("and moves the file", wait(lambda: not os.path.exists(P + "/NEW_1.jpg") and not tiles("NEW_1"), 6))
# --- As on the Mac now
[n for n in app.nodes("Years") if role(n) in ("page tab", "radio button", "tab")][0].do_action(0); check("a picture for each year", wait(lambda: app.nodes("2026", ("list item",)) and app.nodes("2025", ("list item",))), app.said()); picture("years")
app.nodes("2026", ("list item",))[0].do_action(0); check("a year opens its months", wait(lambda: app.nodes("July 2026", ("list item",))), app.said()); app.nodes("July 2026", ("list item",))[0].do_action(0)
check("and a month its photos", wait(lambda: tiles("Harbour") and tiles("Harbour")[0].get_state_set().contains(Atspi.StateType.SELECTED)), app.said()); picture("all-photos")
go("Recently Deleted"); check("what was deleted is kept 30 days", wait(lambda: tiles("NEW_1") and "30 days" in (tiles("NEW_1")[0].get_description() or ""), 8), tiles("NEW_1") and tiles("NEW_1")[0].get_description()); picture("deleted")
click(*at(tiles("NEW_1")[0])); right_click(); app.pick("Recover"); check("and can be recovered", wait(lambda: os.path.exists(P + "/NEW_1.jpg"), 8), os.listdir(P))
go("Library"); wait(lambda: tiles("IMG_300")); click(*at(tiles("IMG_300")[0])); key(CMD, e.KEY_L); check("hidden", wait(lambda: mine().get("hidden") == [P + "/IMG_300.jpg"] and not tiles("IMG_300")), mine().get("hidden"))
go("Hidden"); check("seen only in Hidden", wait(lambda: [t.get_name() for t in tiles()] == ["IMG_300.jpg"]), [t.get_name() for t in tiles()]); click(*at(tiles("IMG_300")[0])); key(CMD, e.KEY_L); check("and back", wait(lambda: not mine().get("hidden")), mine())
go("Library"); click(*at(tiles("IMG_301")[0])); key(CMD, e.KEY_D); check("a copy", wait(lambda: os.path.exists(P + "/IMG_301 copy.jpg"), 8), os.listdir(P))
go("Duplicates"); check("duplicates are found", wait(lambda: len(tiles("IMG_301")) == 2 and app.nodes("Merge All", BUTTON), 10), app.said()); picture("duplicates"); app.press("Merge All"); wait(lambda: app.has("Merge 1 set of duplicates?")); app.press("Merge")
check("and merged", wait(lambda: not os.path.exists(P + "/IMG_301 copy.jpg") and os.path.exists(P + "/IMG_301.jpg"), 8), os.listdir(P))
go("Library"); wait(lambda: tiles("IMG_303")); click(*at(tiles("IMG_303")[0])); key(CMD, e.KEY_I); wait(lambda: app.nodes("Title", TEXT)); fill = lambda n, t: (app.nodes(n, TEXT)[0].do_action(0) if False else click(*at(app.nodes(n, TEXT)[0])), type_text(t), key(e.KEY_ENTER), pump(0.3))
fill("Title", "Lake at dawn"); fill("Keywords", "lake, morning"); picture("titled"); key(e.KEY_ESC); pump(0.4)
check("a title and keywords", wait(lambda: mine().get("notes", {}).get(P + "/IMG_303.jpg", {}).get("title") == "Lake at dawn" and mine()["notes"][P + "/IMG_303.jpg"]["keywords"] == ["lake", "morning"]), mine().get("notes"))
key(CMD, e.KEY_F); type_text("dawn"); check("which are found", wait(lambda: [t.get_name() for t in tiles()] == ["Lake at dawn"] or [t.get_name() for t in steady(app.nodes)(None, ("list item",))] == ["Lake at dawn"]), [t.get_name() for t in steady(app.nodes)(None, ("list item",))]); key(e.KEY_ESC); pump(0.4)
key(CMD, e.KEY_LEFTALT, e.KEY_N); check("a smart album", wait(lambda: app.has("Photos that match")), app.said()); type_text("By Pine"); app.press("Field", None); app.pick("Camera"); click(*at(app.nodes("Words", TEXT)[0])); type_text("pine"); picture("smart-album"); app.press("OK")
check("gathers what matches", wait(lambda: tiles("Dark") and tiles("Harbour") and not tiles("IMG_000"), 8), [t.get_name() for t in tiles()]); check("and is kept", [a["name"] for a in mine().get("smart", [])] == ["By Pine"], mine().get("smart"))
go("Map"); check("photos on a map", wait(lambda: app.nodes("Harbour.jpg", BUTTON), 8), app.said()); picture("map"); app.press("Harbour.jpg"); check("a place shows its photos", wait(lambda: [t.get_name() for t in tiles()] == ["Harbour.jpg"]), [t.get_name() for t in tiles()])
go("Library"); [n for n in app.nodes("Show") if role(n) in BUTTON][0].do_action(0); app.pick("Videos"); check("only videos", wait(lambda: [t.get_name() for t in tiles()] == ["Waves.mp4"]), [t.get_name() for t in tiles()]); picture("show-only")
[n for n in app.nodes("Show") if role(n) in BUTTON + ("toggle button",)][0].do_action(0); app.pick("All Items"); check("all again", wait(lambda: len(tiles()) > 20), len(tiles()))
key(CMD, e.KEY_LEFTSHIFT, e.KEY_F); check("a slideshow fills the screen", wait(lambda: "Slideshow" in app.titles(), 4), app.titles()); pump(2.5); picture("slides"); key(e.KEY_ESC); check("until Escape", wait(lambda: "Slideshow" not in app.titles()), app.titles())
key(CMD, e.KEY_COMMA); check("settings", wait(lambda: "Photos Settings" in app.titles()), app.titles()); picture("settings"); key(CMD, e.KEY_W); pump(0.3); key(CMD, e.KEY_Q); check("it quits", wait(lambda: not app.all(), 6))
app.launch(); check("everything is there at once next time", wait(lambda: tiles("Waves"), 6))
check("nothing crashed", not app.crashed(), app.crashed())
finish()

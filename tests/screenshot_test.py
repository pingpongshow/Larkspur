#!/usr/bin/env python3
"""Pictures and films of the screen. Expects SHELL_BAR=1 PREVIEW_HOME=1 CAPTURE=1 ARGS=Pictures/Scene.png."""
from PIL import Image, ImageChops
from app_rig import *
HOME = "/tmp/preview-home"; DESK = HOME + "/Desktop"; CHOICES = HOME + "/.config/larkspur/screenshot.json"
app = App("Preview", "Preview", HOME); tool = App("Screenshot", "Screenshot", HOME); tool.log = "/tmp/Screenshot.log"; env = app.env
def files(): return sorted((f for f in os.listdir(DESK) if not f.startswith(".")), key=lambda f: os.path.getmtime(f"{DESK}/{f}"))
def choices(**k):
    old = json.load(open(CHOICES)) if os.path.exists(CHOICES) else {}; open(CHOICES, "w").write(json.dumps({**old, **k})); time.sleep(0.3)
def newest(): return Image.open(f"{DESK}/{files()[-1]}")
def after(act, timeout=10):
    """The picture that comes of it."""
    old = set(files()); act(); ok = wait(lambda: set(files()) - old, timeout); time.sleep(0.15); return newest() if ok else None
def cover(): return tool.has("Close", BUTTON) or any(n.get_name().startswith(("Capture ", "Record ")) for n in tool.nodes(None, ("panel", "grouping", "group")))
def alike(a, b): return max(x[1] for x in ImageChops.difference(a.convert("RGB"), b.convert("RGB")).getextrema())
def cross(): return "crosshair" in cursor().lower()
def thumb(): return [n for n in tool.nodes("Screenshot", BUTTON) + tool.nodes("Screen Recording", BUTTON) if n.get_description()]
P = int(WIDTH * SCALE), int(HEIGHT * SCALE)
def px(v): return round(v * SCALE)
check("the app is there", wait(lambda: app.title() == "Scene.png", 10), app.titles()); settle(); pump(0.5)

# --- Nobody else
found = subprocess.run(["wayland-info"], env=env, capture_output=True, text=True).stdout; check("apps see nothing of it", "larkspur_app_manager" in found and "larkspur_capture" not in found and "screencopy" not in found)
refused = subprocess.run([os.path.expanduser("~/larkspur/apps/Screenshot/.build/release/Screenshot")], env=env, capture_output=True, text=True, timeout=10); check("and cannot pass for it", refused.returncode == 1 and "Only the window server" in refused.stderr, refused)

# --- The whole screen
move(WIDTH / 2, HEIGHT - 150); pump(0.3); shot("00-real"); real = Image.open(f"{OUT}/00-real.png"); began = time.time()
got = after(lambda: key(CMD, SHIFT, e.KEY_3)); check("a picture of the screen", got and got.size == P, (got and got.size, P)); print(f"      after {time.time() - began:.2f} s"); check("is named as usual", files()[-1].startswith("Screenshot 20") and files()[-1].endswith(".png") and " at " in files()[-1], files())
box = (0, px(40), px(WIDTH * 0.8), px(HEIGHT * 0.7)); check("and shows what is there", alike(got.crop(box), real.crop(box)) <= 2, alike(got.crop(box), real.crop(box)))
check("as sharp as it is", SCALE == 1 or near(got.info.get("dpi", (0, 0)), (72 * SCALE,) * 2, 1), got.info)
check("a small one is in the corner", wait(thumb)); settle(); pump(0.4); shot("01-thumbnail"); corner = (px(WIDTH - 240), px(HEIGHT - 190), *P); shown = Image.open(f"{OUT}/01-thumbnail.png").crop(corner)
began = time.time(); got = after(lambda: key(CMD, SHIFT, e.KEY_3)); print(f"      the next one after {time.time() - began:.2f} s"); check("which is not in the next picture", alike(got.crop(corner), real.crop(corner)) <= 2 < alike(shown, real.crop(corner)), alike(got.crop(corner), real.crop(corner)))
wait(thumb); check("and goes by itself", wait(lambda: not thumb(), 9))

# --- An area
x, y, w, h = 300, 200, 320, 180
def area(): move(x - 5, y - 5); key(CMD, SHIFT, e.KEY_4); check("the selection begins", wait(cross), cursor()); settle()
def choose_area(): area(); drag((x, y), (x + w, y + h), release=False); shot("02-area"); press(False)
got = after(choose_area); check("an area", got and near(got.size, (px(w), px(h)), 2), got and got.size); box = (px(x), px(y)); part = real.crop((*box, box[0] + got.size[0], box[1] + got.size[1])); check("shows just that part", alike(got, part) <= 2, alike(got, part))
area(); key(e.KEY_ESC); n = len(files()); check("Escape ends it", wait(lambda: not cross())); time.sleep(0.6); check("without a picture", len(files()) == n)
area(); drag((x, y), (x + 100, y + 80), release=False); keyboard.write(e.EV_KEY, e.KEY_SPACE, 1); keyboard.syn(); time.sleep(0.05); [move(x + 100 + i * 5, y + 80 + i * 4) for i in range(11)]; keyboard.write(e.EV_KEY, e.KEY_SPACE, 0); keyboard.syn(); time.sleep(0.05); shot("03-moved"); got = after(lambda: press(False)); part = real.crop((px(x + 50), px(y + 40), px(x + 50) + got.size[0], px(y + 40) + got.size[1])); check("the space bar moves it", near(got.size, (px(100), px(80)), 2) and alike(got, part) <= 2, (got.size, alike(got, part)))
wait(lambda: not thumb(), 9)

# --- A window
win = [f for f in app.frames()][-1]
def window(shadow=True):
    key(CMD, SHIFT, e.KEY_4); wait(cover); pump(0.3); key(e.KEY_SPACE); pump(0.2); move(win[0] + 200, win[1] + 200); pump(0.3); shot("04-window")
    if not shadow: keyboard.write(e.EV_KEY, ALT, 1); keyboard.syn(); time.sleep(0.05)
    click(win[0] + 200, win[1] + 200)
    if not shadow: keyboard.write(e.EV_KEY, ALT, 0); keyboard.syn()
got = after(window); check("a window", got and got.mode == "RGBA" and near(got.size, (px(win[2] + 120), px(win[3] + 120)), 2), got and (got.mode, got.size, win)); got.save(f"{OUT}/05-window.png"); m = px(60); check("is on nothing", got.getpixel((1, 1))[3] < 8 and got.getpixel((m + px(win[2] // 2), m + px(win[3] // 2)))[3] == 255, got.getpixel((1, 1))); check("with its shadow", 10 < got.getpixel((m + px(win[2] // 2), m + px(win[3]) + px(8)))[3] < 200, got.getpixel((m + px(win[2] // 2), m + px(win[3]) + px(8))))
got = after(lambda: window(False)); check("or without", near(got.size, (px(win[2]), px(win[3])), 2) and got.getpixel((0, 0))[3] < 60, (got.size, got.getpixel((0, 0))))

check("it is no app on the Dock", "Screenshot" not in names(), names())

# --- The clipboard
n = len(files()); key(CTRL, CMD, SHIFT, e.KEY_3); import io
def pasted():
    data = copied(app, "image/png"); return Image.open(io.BytesIO(data)) if data[:4] == b"\x89PNG" else None
check("a picture to paste", wait(lambda: pasted() and pasted().size == P, 8)); check("makes no file", len(files()) == n)
pid = subprocess.run(["pgrep", "-x", "Screenshot"], capture_output=True, text=True).stdout.split(); check("the program goes when it is done", wait(lambda: not subprocess.run(["pgrep", "-x", "Screenshot"], capture_output=True).stdout, 32), pid); check("the picture stays", pasted() and pasted().size == P)

# --- The bar
key(CMD, SHIFT, e.KEY_5); check("all there is to choose from", wait(lambda: tool.has("Capture", BUTTON))); settle(); pump(0.3); shot("06-bar"); check("all have names", all(tool.has(s) for s in ("Capture Entire Screen", "Capture Selected Window", "Capture Selected Area", "Record Entire Screen", "Record Selected Area", "Options", "Close")), tool.said())
tool.press("Capture Selected Area", BUTTON + ("toggle button", "radio button", "check box")); area0 = tool.nodes("Capture Selected Area")[0]
def said(): return next((n.get_description() for n in tool.nodes("Capture Selected Area") if "pixels" in (n.get_description() or "")), "")
check("there is a selection", wait(lambda: "pixels" in said()), [(n.get_name(), n.get_description()) for n in tool.nodes()]); w0, h0 = [int(s) for s in said().split(" pixels")[0].split(" by ")]; check("half as wide and high", near((w0, h0), (P[0] / 2, P[1] / 2), 3), said())
l, t = WIDTH / 4, HEIGHT / 4; drag((l, t), (l + 60, t + 40)); check("its corners can be dragged", wait(lambda: near([int(s) for s in said().split(" pixels")[0].split(" by ")], (w0 - px(60), h0 - px(40)), 3)), said()); drag((WIDTH / 2, HEIGHT / 2), (WIDTH / 2 + 30, HEIGHT / 2 - 20)); pump(0.3); shot("07-selection"); check("and it can be moved", f"{px(l + 90)} from the left" in said() or f"{px(l + 90) - 1} from the left" in said(), said())
key(SHIFT, e.KEY_RIGHT); pump(0.2); check("also with the keys", any(f"{px(l + 100) - d} from the left" in said() for d in (0, 1)), said())
tool.press("Options"); pump(0.3); shot("08-options"); check("the menu", {"Desktop", "Clipboard", "Mail", "Preview", "5 Seconds", "Show Mouse Pointer"} <= {i.get_name() for i in tool.menu_items()}, [i.get_name() for i in tool.menu_items()]); tool.pick("5 Seconds"); got_at = time.time(); settle(); old = set(files()); key(e.KEY_ENTER); check("it counts down", wait(lambda: any("seconds left" in (n.get_name() or "") for n in tool.nodes()), 3), tool.said()); settle(); shot("09-timer"); check("then takes it", wait(lambda: set(files()) - old, 9) and time.time() - got_at > 4.5, time.time() - got_at); pump(0.3); check("at its size", near(newest().size, (w0 - px(60), h0 - px(40)), 3), newest().size); choices(delay=0)
check("the choices are kept", json.load(open(CHOICES))["area"][2] > 0)
wait(thumb); settle(); r = None
key(CMD, SHIFT, e.KEY_5); wait(lambda: tool.has("Capture", BUTTON)); settle(); check("the selection too", wait(lambda: near([int(s) for s in said().split(" pixels")[0].split(" by ")], (w0 - px(60), h0 - px(40)), 3)), said()); key(e.KEY_ESC); check("Escape closes it", wait(lambda: not tool.has("Capture", BUTTON)))

# --- A film
choices(showsPointer=True)
key(CMD, SHIFT, e.KEY_5); wait(lambda: tool.has("Capture", BUTTON)); tool.press("Record Selected Area", BUTTON + ("toggle button", "radio button", "check box")); pump(0.3); check("the button says so", tool.has("Record", BUTTON)); tool.press("Record")
stop = lambda: [n for n in everything(shell()) if n.get_name() == "Stop Screen Recording"]
check("the menu bar shows it", wait(stop, 6)); began = time.time(); settle(); shot("10-recording")
for i in range(90): move(WIDTH / 2 + 200 * __import__("math").cos(i / 9), HEIGHT / 2 + 120 * __import__("math").sin(i / 9)); time.sleep(0.02)
time.sleep(1.0); stop()[0].do_action(0); length = time.time() - began; check("and ends it", wait(lambda: not stop(), 10)); film = f"{DESK}/{files()[-1]}"; check("a film", film.endswith(".mp4"), files()); pump(0.5)
info = json.loads(subprocess.run(["ffprobe", "-v", "error", "-count_frames", "-show_streams", "-show_format", "-of", "json", film], capture_output=True, text=True).stdout or "{}"); s = info.get("streams", [{}])[0]; check("that plays everywhere", s.get("codec_name") == "h264" and s.get("pix_fmt") == "yuv420p", s); check("as long as it took", abs(float(info["format"]["duration"]) - length) < 0.9, (info["format"]["duration"], length)); check("smoothly", int(s.get("nb_read_frames", 0)) > 60, s.get("nb_read_frames")); print("     ", s.get("width"), s.get("height"), s.get("nb_read_frames"), "pictures,", info["format"]["duration"], "s")
check("its size is even and right", near((s["width"], s["height"]), (w0 - px(60), h0 - px(40)), 3) and s["width"] % 2 == s["height"] % 2 == 0); subprocess.run(["ffmpeg", "-y", "-v", "error", "-i", film, "-frames:v", "1", f"{OUT}/11-film.png"]); check("a small one of it", wait(thumb)); settle(); pump(0.3); shot("12-film-thumbnail"); wait(lambda: not thumb(), 9)
key(CMD, SHIFT, e.KEY_5); wait(lambda: tool.has("Record", BUTTON)); tool.press("Record Entire Screen", BUTTON + ("toggle button", "radio button", "check box")); n = len(files()); tool.press("Record"); wait(stop, 6); time.sleep(1.5); key(CTRL, CMD, e.KEY_ESC); check("the key ends it too", wait(lambda: not stop(), 10)); check("the whole screen", len(files()) == n + 1 and files()[-1].endswith(".mp4"), files())
info = json.loads(subprocess.run(["ffprobe", "-v", "error", "-show_streams", "-of", "json", f"{DESK}/{files()[-1]}"], capture_output=True, text=True).stdout); check("in full size", (info["streams"][0]["width"], info["streams"][0]["height"]) == P, info["streams"][0]["width"])

# --- What the small picture is for
choices(subject="area"); key(CMD, SHIFT, e.KEY_3); check("the next one", wait(lambda: any("Screenshot" in (n.get_description() or "") for n in thumb()), 8)); settle(); pump(0.4); at = (WIDTH - 24 - 60, HEIGHT - 24 - 40); name = files()[-1]
move(*at); time.sleep(6); check("it stays while the mouse is on it", thumb()); right_click(); check("its menu", wait(lambda: {"Show in Home", "Delete"} <= {i.get_name() for i in tool.menu_items()}), [i.get_name() for i in tool.menu_items()]); shot("13-menu"); tool.pick("Delete"); check("deletes it", wait(lambda: name not in files())); check("and it goes", wait(lambda: not thumb(), 4))
key(CMD, SHIFT, e.KEY_3); wait(thumb, 8); settle(); pump(0.4); name = files()[-1]; click(*at); check("a click opens it", wait(lambda: name in app.titles(), 12), app.titles()); check("to draw on it", wait(lambda: app.has("Arrow") or app.has("Draw"), 5), app.said()[:60]); check("in front", wait(lambda: app.title() == name, 4), app.title()); settle(); shot("14-markup")

# --- It can be dragged, and found like an app
key(CMD, SHIFT, e.KEY_3); wait(thumb, 8); settle(); pump(0.4); name = files()[-1]; move(*at); press(True)
for i in range(1, 31): move(at[0] - i * 4, at[1] - i); time.sleep(0.012)
shot("15-drag"); still(); bin = middle("Trash")
for i in range(1, 31): move(at[0] - 120 + (bin[0] - at[0] + 120) * i / 30, at[1] - 30 + (bin[1] - at[1] + 30) * i / 30); time.sleep(0.012)
for _ in range(6): move(*middle("Trash")); time.sleep(0.06)
press(False); check("dragged into the Trash", wait(lambda: name not in files(), 6), files()); check("it is done with", wait(lambda: not thumb(), 4)); away()
# --- Saved to Preview, as on the Mac: it opens there at once
choices(opensIn="preview"); before = set(files()); key(CMD, SHIFT, e.KEY_3); check("Preview opens the new one", wait(lambda: any(t.startswith("Screenshot 20") and t not in before for t in app.titles()) and len(files()) == len(before) + 1, 12), (app.titles(), files()[-2:]))
check("without the small picture", not thumb()); settle(); pump(0.4); shot("15b-preview"); choices(opensIn=None); key(CMD, e.KEY_W); pump(0.5)
key(CMD, e.KEY_SPACE); pump(0.8); type_text("screenshot"); pump(1.0); shot("16-search"); key(e.KEY_ENTER); check("Search opens it", wait(lambda: tool.has("Close", BUTTON), 8)); key(e.KEY_ESC); check("and it closes", wait(lambda: not tool.has("Capture", BUTTON)))

# --- Print Screen, and the end
key(99); check("the key of PCs", wait(lambda: tool.has("Close", BUTTON))); key(e.KEY_ESC); wait(lambda: not tool.has("Close", BUTTON))
check("nothing crashed", not tool.crashed() and not app.crashed(), (tool.crashed(), app.crashed())); check("nothing was said", not open(tool.log).read().strip(), open(tool.log).read()[-600:]); finish()

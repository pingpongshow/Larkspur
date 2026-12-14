#!/usr/bin/env python3
"""What draws previews of unknown files is locked in: a decoder that has been taken over reaches nothing.
No screen needed. Puts a pretended decoder into /usr/local/bin for a moment, so it needs sudo."""
import atexit, os, shutil, struct, subprocess, sys, tempfile
EXE = os.path.expanduser("~/larkspur/apps/Files/.build/release/Files"); FAKE = "/usr/local/bin/ffmpegthumbnailer"; bad = 0
def check(name, ok, more=""):
    global bad; bad += not ok; print("ok   " if ok else "FAIL ", name, "" if ok else more)
def make(path, size=256):
    T = tempfile.mkdtemp(prefix="larkspur-"); out = subprocess.run([EXE, "--thumbnail", path, str(size), "1", T], capture_output=True); shutil.rmtree(T, True)
    if out.returncode or len(out.stdout) < 8: return None
    w, h = struct.unpack("ii", out.stdout[:8]); return (w, h, out.stdout[8:]) if len(out.stdout) == 8 + w * h * 4 else None
D = tempfile.mkdtemp(prefix="lock-", dir=os.path.expanduser("~")); atexit.register(shutil.rmtree, D, True)
open(D + "/secret", "w").write("secret"); open(D + "/film.mp4", "w").write("film")
from PIL import Image
Image.new("RGB", (64, 32), "red").save(D + "/a.png"); Image.new("RGB", (64, 32), "red").save(D + "/b.gif"); Image.new("RGB", (640, 320), "red").save(D + "/c.pdf")
for name in ("a.png", "b.gif", "c.pdf"): got = make(f"{D}/{name}"); check(f"{name} is drawn", got is not None and abs(got[0] / got[1] - 2) < 0.1, got and got[:2])
open(D + "/d.svg", "w").write('<svg xmlns="http://www.w3.org/2000/svg" width="64" height="32"><rect width="64" height="32" fill="red"/></svg>'); got = make(D + "/d.svg"); check("d.svg is drawn", got is not None, got and got[:2])
if shutil.which("ffmpeg"):
    subprocess.run(["ffmpeg", "-loglevel", "error", "-f", "lavfi", "-i", "testsrc=size=320x160:duration=2", "-pix_fmt", "yuv420p", D + "/e.mp4"], check=True); got = make(D + "/e.mp4"); check("a film is drawn", got is not None, got)
info = subprocess.run([EXE, "--document-info", D + "/c.pdf"], capture_output=True, text=True).stdout; check("the pages of a document are counted", "Pages:" in info, info)
font = subprocess.run(["fc-match", "-f", "%{file}", "sans"], capture_output=True, text=True).stdout; check("a font is drawn", make(font) is not None, font)

# Each attempt is one pixel: white if it worked.
open(D + "/fake", "w").write(f"""#!/usr/bin/python3 -I
import os, socket, subprocess, sys, zlib, struct
def see(f):
    try: f(); return 255
    except BaseException: return 0
def new(p): open(p, "w").write("x")
out = sys.argv[sys.argv.index("-o") + 1]
tries = [lambda: open("{D}/film.mp4").read(), lambda: new(os.path.dirname(out) + "/mine"),
  lambda: open("{D}/secret").read(), lambda: os.listdir("{D}"), lambda: new("{D}/new"), lambda: new("{D}/film.mp4"), lambda: os.unlink("{D}/secret"), lambda: new("/tmp/lock-new"),
  lambda: socket.socket(), lambda: socket.socket(socket.AF_UNIX), lambda: os.kill({os.getpid()}, 0), lambda: open("/proc/{os.getpid()}/environ").read(),
  lambda: os.listdir("/run/user/{os.getuid()}"), lambda: open("/etc/passwd").read(), lambda: subprocess.run(["{D}/secret-program"], check=True), lambda: os.unshare(os.CLONE_NEWUSER), lambda: subprocess.run(["/usr/bin/sudo", "-n", "true"], check=True, stderr=subprocess.DEVNULL)]
row = bytes(see(t) for t in tries)
def part(k, d): return struct.pack(">I", len(d)) + k + d + struct.pack(">I", zlib.crc32(k + d))
open(out, "wb").write(b"\\x89PNG\\r\\n\\x1a\\n" + part(b"IHDR", struct.pack(">IIBBBBB", len(row), 1, 8, 0, 0, 0, 0)) + part(b"IDAT", zlib.compress(b"\\0" + row)) + part(b"IEND", b""))
"""); open(D + "/secret-program", "w").write("#!/bin/sh\nexit 0\n"); os.chmod(D + "/secret-program", 0o755)
atexit.register(subprocess.run, ["sudo", "rm", "-f", FAKE]); subprocess.run(["sudo", "install", "-m755", D + "/fake", FAKE], check=True)
got = make(D + "/film.mp4", 18); names = ["reads the file", "writes in its own folder", "reads another file", "lists the folder", "makes a file", "changes the file", "removes a file", "writes into /tmp", "opens a connection", "reaches programs here",
    "signals others", "looks into others", "sees what the session has", "reads who is here", "runs a program of the user", "makes surroundings of its own", "becomes the administrator"]
check("the pretended decoder was used", got is not None and got[0] == len(names), got)
for i, name in enumerate(names if got else []): check(f"{'it' if i < 2 else 'it never'} {name}", (got[2][i * 4] > 128) == (i < 2))
print(f"{bad} FAILED" if bad else "ALL PASSED"); sys.exit(bad > 0)

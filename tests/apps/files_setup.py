"""A home folder for testing Files: always the same one."""
import glob, os, shutil, struct, time, zlib
HOME = "/tmp/files-home"
shutil.rmtree(HOME, ignore_errors=True)
for name in ("Desktop", "Documents", "Downloads", "Music", "Pictures", "Videos", "Documents/Letters", "Documents/Letters/Old", "Documents/Taxes", ".config/larkspur", ".local/share"):
    os.makedirs(f"{HOME}/{name}")
with open(HOME + "/.config/user-dirs.dirs", "w") as f:
    for key, name in (("DESKTOP", "Desktop"), ("DOWNLOAD", "Downloads"), ("DOCUMENTS", "Documents"), ("MUSIC", "Music"), ("PICTURES", "Pictures"), ("VIDEOS", "Videos")):
        f.write(f'XDG_{key}_DIR="$HOME/{name}"\n')
def put(name, content, age=0):
    path = f"{HOME}/{name}"
    with open(path, "wb") as f: f.write(content if isinstance(content, bytes) else content.encode())
    when = 1765000000 - age * 86400; os.utime(path, (when, when))
def png(w, h, color):
    rows = b"".join(b"\0" + bytes(c * (x + y + w) // (2 * w + h) for x in range(w) for c in color) for y in range(h))
    part = lambda kind, data: struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    return b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + part(b"IDAT", zlib.compress(rows)) + part(b"IEND", b"")
put("Documents/Alpha.txt", "The first file.\n" * 20, 3)
put("Documents/Budget 2026.csv", "a,b\n1,2\n" * 300, 1)
put("Documents/Notes.md", "# Notes\n\nSome text.\n", 10)
put("Documents/A file with a very long name that does not fit anywhere at all.txt", "long", 2)
put("Documents/.secret", "hidden", 2)
put("Documents/Letters/To Anna.txt", "Dear Anna,\n", 5)
put("Documents/Letters/To Ben.txt", "Dear Ben,\n", 4)
put("Documents/Letters/Old/1999.txt", "Long ago.\n", 400)
put("Documents/script.py", "print('hello')\n" * 30, 6)
put("Documents/archive.tar.gz", os.urandom(40000), 7)
os.symlink("Alpha.txt", HOME + "/Documents/Link to Alpha.txt")
os.setxattr(HOME + "/Documents/Notes.md", "user.xdg.tags", b"Red,Blue")
for i, color in enumerate([(250, 120, 90), (90, 160, 250), (120, 210, 130), (240, 200, 80), (190, 120, 240)]): put(f"Pictures/Colour {i + 1}.png", png(300, 200 if i % 2 else 400, color), i)
for path in glob.glob(os.path.expanduser("~/larkspur/artwork/wallpapers/*.jpg"))[:2]: shutil.copy(path, HOME + "/Pictures")
for i in range(1, 121): put(f"Downloads/Item {i}.txt", "x" * i, i % 30)

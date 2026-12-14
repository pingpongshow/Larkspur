#!/usr/bin/env python3
"""Sends the window server random requests over every protocol it offers.

Usage: fuzz.py OUT [SECONDS] [SEED]. Every connection binds some globals, then
makes objects and calls them, some with sensible values, some from the edges of
what is allowed and beyond, and whole junk now and then. It learns which requests
get it thrown out and makes fewer of those, to get further. Meanwhile somebody
uses the mouse and the keyboard. The server may drop the connection; it may
not crash, hang, or let the other windows go.
"""
import array, glob, os, random, select, socket, struct, sys, threading, time
import xml.etree.ElementTree as ET
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import mdbg, rig

HERE = os.path.dirname(os.path.abspath(__file__))
end = 0.0
SECONDS = float(sys.argv[2]) if len(sys.argv) > 2 else 60
SEED = int(sys.argv[3]) if len(sys.argv) > 3 else int(time.time())
INTERFACES = {}
files = ["/usr/share/wayland/wayland.xml", # Stable ones first, as drafts used some of the same names.
         *sorted(glob.glob("/usr/share/wayland-protocols/**/*.xml", recursive=True), key=lambda f: "/stable/" not in f),
         *glob.glob(HERE + "/../protocols/*.xml"),
         *glob.glob(os.path.expanduser("~/.cargo/registry/src/*/wayland-protocols*/**/*.xml"), recursive=True),
         *glob.glob(os.path.expanduser("~/.cargo/registry/src/*/smithay-0.7.0/**/*.xml"), recursive=True)]
for f in files:
    try: root = ET.parse(f).getroot()
    except ET.ParseError: continue
    for i in root.iter("interface"):
        def messages(kind):
            return [(m.get("name"), m.get("type") == "destructor", int(m.get("since", 1)),
                     [(a.get("type"), a.get("interface"), a.get("allow-null") == "true") for a in m.findall("arg")])
                    for m in i.findall(kind)]
        if i.get("name") not in INTERFACES: INTERFACES[i.get("name")] = (messages("request"), messages("event"))

INTS = [0, 1, -1, 2, 3, 7, 16, 100, 640, 4096, 65535, 65536, 2**30, 2**31 - 1, -2**31, -2**31 + 1, -100]
TEXT = ["", "a", "text/plain;charset=utf-8", "x" * 3000, "\U0001F600́", "../../etc", "file:///", "org.example.App", "%s%n"]
seen_globals, sent, reasons = set(), {}, {}
thrown_out = {}   # by request: how often it was made alone, and how often that was the end

# Numbers that have to fit together, or the connection ends right there.
SANE = {"wl_shm.create_pool": [1 << 20], "wl_shm_pool.resize": [1 << 20], "wl_shm_pool.create_buffer": [0, 120, 90, 480, 0],
        "wl_surface.attach": [0, 0], "wl_surface.set_buffer_scale": [1], "wl_surface.set_buffer_transform": [1]}

class Connection:
    def __init__(self, rng, path=None):
        self.rng, self.objects, self.next, self.inbox, self.globals, self.out = rng, {1: ("wl_display", 1)}, 2, b"", [], b""
        self.serials = [0]
        self.wild = rng.choice([0, 0, 0.02, 0.5])   # how often values make no sense
        self.careful = rng.random() < 0.3           # wait after each, to learn from it
        self.last = None
        self.s = socket.socket(socket.AF_UNIX); self.s.settimeout(3)
        self.s.connect(path or os.path.join(os.environ["XDG_RUNTIME_DIR"], mdbg.display()))
    def new(self, interface, version):
        i = self.next; self.next += 1; self.objects[i] = (interface, version); return i
    def send(self, obj, opcode, body, fds=()):
        data = struct.pack("<II", obj, (len(body) + 8) << 16 | opcode) + body
        self.s.sendmsg([data], [(socket.SOL_SOCKET, socket.SCM_RIGHTS, array.array("i", fds))] if fds else [])
        for fd in fds: os.close(fd)
    def receive(self, timeout=0.0):
        while select.select([self.s], [], [], timeout)[0]:
            data, fds, *_ = socket.recv_fds(self.s, 65536, 28)
            for fd in fds: os.close(fd)
            if not data: raise ConnectionError
            self.inbox += data; timeout = 0
        while len(self.inbox) >= 8:
            obj, word = struct.unpack_from("<II", self.inbox); size = word >> 16
            if len(self.inbox) < size: break
            self.event(obj, word & 0xffff, self.inbox[8:size]); self.inbox = self.inbox[size:]
    def event(self, obj, opcode, body):
        name, version = self.objects.get(obj, (None, 0))
        if name == "wl_display" and opcode == 0:
            about, code, size = struct.unpack_from("<III", body); why = body[12:12 + size - 1].decode(errors="replace")
            why = f"{self.objects.get(about, ('?',))[0]} {code}: {why}"[:90]; reasons[why] = reasons.get(why, 0) + 1
            raise ConnectionError
        if name == "wl_registry" and opcode == 0:
            n, size = struct.unpack_from("<II", body); text = body[8:8 + size - 1].decode()
            v, = struct.unpack_from("<I", body, 8 + (size + 3) // 4 * 4); self.globals.append((n, text, v)); seen_globals.add(text)
        if name not in INTERFACES: return
        try: self.take(name, version, obj, opcode, body)
        except struct.error: pass   # an object that is gone, its number used again
    def take(self, name, version, obj, opcode, body):
        events = INTERFACES[name][1]
        if opcode >= len(events): return
        at = 0
        for kind, interface, _ in events[opcode][3]:
            if kind in ("string", "array"):
                size, = struct.unpack_from("<I", body, at); at += 4 + (size + 3) // 4 * 4
            elif kind != "fd":
                value, = struct.unpack_from("<I", body, at); at += 4
                if kind == "new_id" and interface: self.objects[value] = (interface, version)
                if kind == "uint": self.serials = (self.serials + [value])[-8:]
        if name == "xdg_wm_base" and opcode == 0: self.send(obj, 3, body)
        if name == "xdg_surface" and opcode == 0 and self.rng.random() < 0.9: self.send(obj, 4, body)
    def roundtrip(self):
        self.send(1, 0, struct.pack("<I", self.new("wl_callback", 1))); self.receive(1.0)
    def a_file(self):
        fd = os.memfd_create("fuzz"); os.ftruncate(fd, self.rng.choice([0, 1, 4096, 65536, 4 * 640 * 480, 1 << 20, 1 << 20])); return fd
    def value(self, kind, interface, nullable, version):
        r, fds = self.rng, []
        if r.random() >= self.wild:
            if kind == "int": return struct.pack("<i", r.choice([0, 0, 1, 1, 2, 10, 50, 100, 200, 300])), []
            if kind == "fixed": return struct.pack("<i", r.choice([0, 1, 10, 50, 100, 200]) * 256), []
            if kind == "uint": return struct.pack("<I", self.serials[-1] if r.random() < 0.4 else r.choice([0, 1, 1, 2, 3, 4, 8])), []
        if kind == "int": body = struct.pack("<i", r.choice(INTS) if r.random() < 0.5 else r.randint(-50, 900))
        elif kind == "uint": body = struct.pack("<I", r.choice(self.serials) if r.random() < 0.4 else r.choice(INTS) & 0xffffffff if r.random() < 0.5 else r.randint(0, 12))
        elif kind == "fixed": body = struct.pack("<i", r.choice(INTS) if r.random() < 0.4 else r.randint(-5, 900) * 256)
        elif kind == "fd": return b"", [self.a_file()]
        elif kind == "array": data = os.urandom(r.choice([0, 4, 8, 64])); body = struct.pack("<I", len(data)) + data
        elif kind == "string":
            if nullable and r.random() < 0.3: body = struct.pack("<I", 0)
            else:
                data = r.choice(TEXT).encode() + b"\0"; body = struct.pack("<I", len(data)) + data + b"\0" * (-len(data) % 4)
        elif kind == "object":
            fit = [i for i, (n, _) in self.objects.items() if n == interface or not interface]
            if not fit and not nullable and r.random() < 0.97: raise LookupError
            body = struct.pack("<I", 0 if not fit or nullable and r.random() < 0.25 else r.choice(fit[-6:]) if r.random() < 0.995 else r.randint(0, 99))
        elif kind == "new_id": body = struct.pack("<I", self.new(interface, version))
        return body, fds
    def call(self, obj=None, which=None):
        r = self.rng
        if obj is None: obj = r.choice(list(self.objects)[-40:] if r.random() < 0.6 else list(self.objects))
        name, version = self.objects[obj]
        def likely(title):
            alone, ends = thrown_out.get(f"{name}.{title}", (0, 0))
            return r.random() > 0.95 * ends / (alone + 1) or r.random() < self.wild / 10
        requests = [(i, q) for i, q in enumerate(INTERFACES.get(name, ([],))[0]) if q[2] <= version and (q[0] == which if which else likely(q[0]))]
        if not requests or name in ("wl_registry", "wl_display"): return
        opcode, (title, destroys, _, args) = r.choice(requests)
        if destroys and r.random() < 0.7 and which is None: return
        body, fds, first = b"", [], self.next
        try:
            sane = iter(SANE.get(f"{name}.{title}", ()) if r.random() >= self.wild else ())
            for kind, interface, nullable in args:
                b, f = self.value(kind, interface, nullable, version)
                if kind in ("int", "uint") and (number := next(sane, None)) is not None: b = struct.pack("<i", number)
                body += b; fds += f
        except LookupError:
            # Numbers of objects must not leave a gap.
            for i in range(first, self.next): del self.objects[i]
            self.next = first
            for fd in fds: os.close(fd)
            return
        sent[f"{name}.{title}"] = sent.get(f"{name}.{title}", 0) + 1
        self.last = f"{name}.{title}"
        self.send(obj, opcode, body, fds)
        if self.careful:
            alone, ends = thrown_out.get(self.last, (0, 0)); thrown_out[self.last] = (alone + 1, ends + 1)
            self.roundtrip(); thrown_out[self.last] = (alone + 1, ends)
        if destroys: self.objects.pop(obj, None)
    def one(self, name):
        fit = [i for i, (n, _) in self.objects.items() if n == name]; return fit[-1] if fit else None
    def window(self):
        """A proper window with a picture, so that random calls reach deeper."""
        c, shm, base = self.one("wl_compositor"), self.one("wl_shm"), self.one("xdg_wm_base")
        if not (c and shm and base): return
        s = self.new("wl_surface", self.objects[c][1]); self.send(c, 0, struct.pack("<I", s))
        x = self.new("xdg_surface", self.objects[base][1]); self.send(base, 2, struct.pack("<II", x, s))
        t = self.new("xdg_toplevel", self.objects[base][1]); self.send(x, 1, struct.pack("<I", t))
        self.send(s, 6, b""); self.roundtrip()
        fd = os.memfd_create("w"); os.ftruncate(fd, 4 * 200 * 150)
        p = self.new("wl_shm_pool", 1); self.send(shm, 0, struct.pack("<Ii", p, 4 * 200 * 150), [fd])
        b = self.new("wl_buffer", 1); self.send(p, 0, struct.pack("<IiiiiI", b, 0, 200, 150, 800, 1))
        self.send(s, 1, struct.pack("<Iii", b, 0, 0)); self.send(s, 2, struct.pack("<iiii", 0, 0, 200, 150)); self.send(s, 6, b"")
        self.roundtrip()
    def run(self):
        r = self.rng
        registry = self.new("wl_registry", 1); self.send(1, 1, struct.pack("<I", registry)); self.roundtrip()
        core = {"wl_compositor", "wl_shm", "xdg_wm_base", "wl_seat", "wl_subcompositor", "wl_output"}
        for n, name, v in self.globals:
            if name in core or r.random() < 0.7:
                v = r.randint(1, v) if name not in core else v; data = name.encode() + b"\0"
                self.send(registry, 0, struct.pack("<II", n, len(data)) + data + b"\0" * (-len(data) % 4) + struct.pack("<II", v, self.new(name, v)))
        for _ in range(r.randint(0, 3)): self.window()
        for step in range(r.randint(20, 800)):
            self.call()
            if step % 10 == 0: self.receive()
            if r.random() < 0.06 and (s := self.one("wl_surface")): self.call(s, "commit")
            if r.random() < 0.01: self.roundtrip()
            if r.random() < 0.0004: self.s.send(os.urandom(r.randint(1, 5000)))
        self.receive(0.02); time.sleep(0.01)

def play():
    """Somebody at the desk. Clicks stay clear of the window that must survive."""
    r = random.Random(SEED); keep = rig.windows()[0][:4]
    letters = [getattr(rig.e, f"KEY_{c}") for c in "ABCDEFGHIJ"] + [rig.e.KEY_ESC, rig.e.KEY_ENTER, rig.e.KEY_BACKSPACE]
    while time.time() < end:
        x, y = r.uniform(0, rig.WIDTH), r.uniform(0, rig.HEIGHT); rig.move(x, y)
        inside = keep[0] - 9 < x < keep[0] + keep[2] + 9 and keep[1] - 9 < y < keep[1] + keep[3] + 9
        if not inside and r.random() < 0.4:
            if r.random() < 0.5: rig.click(x, y)
            else: rig.drag((x, y), (r.uniform(0, rig.WIDTH), r.uniform(0, rig.HEIGHT)), seconds=0.15)
        if r.random() < 0.3: rig.key(r.choice(letters))
        if r.random() < 0.03: rig.key(rig.CMD, rig.e.KEY_M)

def main():
    global end
    rng = random.Random(SEED)
    print(f"seed {SEED}", flush=True)
    before, end, runs, dropped, slowest = mdbg.send("windows"), time.time() + SECONDS, 0, 0, 0.0
    threading.Thread(target=play, daemon=True).start()
    def ping():
        nonlocal slowest
        t = time.time(); answer = mdbg.send("windows"); slowest = max(slowest, time.time() - t); return answer
    while time.time() < end:
        seed = rng.randrange(2**32); runs += 1
        connection = None
        try: connection = Connection(random.Random(seed)); connection.run()
        except (ConnectionError, socket.timeout):
            dropped += 1
            try: connection.receive(0.1)   # the reason
            except (ConnectionError, socket.timeout): pass
        except OSError as err: print("     ", err)
        finally:
            if connection: connection.s.close()
        try: ping()
        except OSError as err:
            print(f"FAIL  the window server is gone after connection {runs}, seed {seed}: {err}"); sys.exit(1)
    time.sleep(1)
    after = ping()
    names = lambda text: sorted(l.split()[-1] for l in text.splitlines())
    print(f"      {runs} connections, {dropped} dropped for breaking the rules, {sum(sent.values())} random requests of {len(sent)} kinds; slowest answer {slowest * 1000:.0f} ms")
    if os.environ.get("REASONS"): print("\n".join(f"{n:6} {w}" for w, n in sorted(reasons.items(), key=lambda i: -i[1])[:25]))
    print("      never bound:", ", ".join(sorted(g for g in seen_globals if not any(k.startswith(g + ".") for k in sent))) or "nothing")
    ok = names(before) == names(after) and slowest < 2
    print(("PASS" if ok else f"FAIL {before!r} {after!r}") + "  the other windows are as they were")
    print("ALL PASSED" if ok else "1 FAILED"); sys.exit(not ok)

if __name__ == "__main__": main()

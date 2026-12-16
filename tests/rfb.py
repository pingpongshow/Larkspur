"""A small remote desktop (VNC) viewer that signs in with security type 30 (Diffie-Hellman), as some viewers do."""
import hashlib, os, socket, struct, subprocess, time

class Viewer:
    def __init__(self, host, port, user, password):
        self.s = socket.create_connection((host, port), timeout=60)
        assert self.read(12) == b"RFB 003.008\n"
        self.s.sendall(b"RFB 003.008\n")
        self.offered = list(self.read(self.read(1)[0]))
        assert 30 in self.offered, f"no type 30 sign-in, only {self.offered}"
        self.s.sendall(bytes([30]))
        self.sign_in(user, password)
        result, = struct.unpack(">I", self.read(4))
        if result:
            raise PermissionError("signing in was refused")
        self.s.sendall(b"\1")  # Share the screen with other viewers.
        self.width, self.height = struct.unpack(">HH", self.read(4))
        self.read(16)
        self.name = self.read(struct.unpack(">I", self.read(4))[0]).decode()
        # 32 bits a pixel: red, green, blue, unused.
        self.s.sendall(struct.pack(">BxxxBBBBHHHBBBxxx", 0, 32, 24, 0, 1, 255, 255, 255, 0, 8, 16))
        self.s.sendall(struct.pack(">BxHi", 2, 1, 0))  # Plain pixels only.
        self.picture = bytearray(self.width * self.height * 4)
        self.clipboard = None

    def read(self, n):
        out = b""
        while len(out) < n:
            part = self.s.recv(n - len(out))
            if not part: raise ConnectionError("the server hung up")
            out += part
        return out

    def sign_in(self, user, password):
        generator, size = struct.unpack(">HH", self.read(4))
        prime, theirs = (int.from_bytes(self.read(size), "big") for _ in range(2))
        mine = int.from_bytes(os.urandom(size), "big") % prime
        shared = pow(theirs, mine, prime).to_bytes(size, "big")
        fields = b"".join((text.encode() + b"\0").ljust(64, b"\0") for text in (user, password))
        secret = subprocess.run(
            ["openssl", "enc", "-aes-128-ecb", "-nopad", "-K", hashlib.md5(shared).hexdigest()],
            input=fields, capture_output=True, check=True).stdout
        self.s.sendall(secret + pow(generator, mine, prime).to_bytes(size, "big"))

    def update(self, changes_only=True, timeout=10):
        """Waits for news and draws it. Returns the changed parts, or None."""
        self.s.sendall(struct.pack(">BBHHHH", 3, changes_only, 0, 0, self.width, self.height))
        self.s.settimeout(timeout)
        try:
            while True:
                kind = self.read(1)[0]
                if kind == 0: break
                elif kind == 3:
                    self.read(3); self.clipboard = self.read(struct.unpack(">I", self.read(4))[0])
                elif kind != 2: raise ValueError(f"unexpected message {kind}")
        except TimeoutError:
            return None
        finally:
            self.s.settimeout(60)
        parts = []
        for _ in range(struct.unpack(">xH", self.read(3))[0]):
            x, y, w, h, encoding = struct.unpack(">HHHHi", self.read(12))
            assert encoding == 0, encoding
            data = self.read(w * h * 4)
            for row in range(h):
                at = ((y + row) * self.width + x) * 4
                self.picture[at:at + w * 4] = data[row * w * 4:(row + 1) * w * 4]
            parts.append((x, y, w, h))
        return parts

    def pointer(self, x, y, buttons=0):
        self.s.sendall(struct.pack(">BBHH", 5, buttons, round(x), round(y)))

    def key(self, symbol, down):
        self.s.sendall(struct.pack(">BBxxI", 4, down, symbol))

    def type(self, text):
        for c in text:
            self.key(ord(c), 1); self.key(ord(c), 0); time.sleep(0.02)

    def copy(self, text):
        data = text.encode("latin-1")
        self.s.sendall(struct.pack(">BxxxI", 6, len(data)) + data)

    def close(self):
        self.s.close()

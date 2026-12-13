#!/usr/bin/env python3
"""Answers as greetd does, on the socket named first. The password is "larkspur" for everybody;
kim needs none. What it was asked is written to the file named second."""
import json, os, socket, struct, sys, time
path, out = sys.argv[1:]
if os.path.exists(path): os.unlink(path)
s = socket.socket(socket.AF_UNIX); s.bind(path); s.listen(4); log = open(out, "w", buffering=1)
def take(c, n):
    data = b""
    while len(data) < n:
        part = c.recv(n - len(data))
        if not part: raise EOFError
        data += part
    return data
while True:
    c, _ = s.accept(); who = None
    try:
        while True:
            m = json.loads(take(c, struct.unpack("=I", take(c, 4))[0])); kind = m["type"]; ok = {"type": "success"}
            log.write(json.dumps(m) + "\n")
            if kind == "create_session":
                who = m["username"]; ok = {"type": "auth_message", "auth_message_type": "secret", "auth_message": "Password: "}
            elif kind == "post_auth_message_response":
                time.sleep(0.2)
                if not (m.get("response") == "larkspur" or who == "kim" and not m.get("response")): ok = {"type": "error", "error_type": "auth_error", "description": "pam_authenticate: AUTH_ERR"}
            data = json.dumps(ok).encode(); c.sendall(struct.pack("=I", len(data)) + data)
    except EOFError: c.close()

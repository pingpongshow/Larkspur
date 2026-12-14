#!/usr/bin/env python3
"""The keyring asks for its password in a window of ours. SHELL_BAR=1."""
import atexit, shutil
from settings_rig import *
H = "/tmp/keyring-home"; shutil.rmtree(H, ignore_errors=True); os.makedirs(H + "/ring", mode=0o700)
env = {**os.environ, "HOME": H, "XDG_DATA_HOME": H + "/data", "LANG": "C.UTF-8"}
subprocess.run(["systemctl", "--user", "stop", "gnome-keyring-daemon.socket", "gnome-keyring-daemon.service"], stderr=subprocess.DEVNULL); atexit.register(lambda: subprocess.run(["systemctl", "--user", "restart", "gnome-keyring-daemon"], stderr=subprocess.DEVNULL))
def ring():
    p = subprocess.Popen(["gnome-keyring-daemon", "--replace", "--foreground", "--components=secrets", "--control-directory", H + "/ring"], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL); atexit.register(p.kill); time.sleep(1.2); return p
def tool(*words, say=""):
    p = subprocess.Popen(["secret-tool", *words], env=env, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True); p.stdin.write(say); p.stdin.close(); return p
def inside(): return [n for n in everything(shell()) if n.get_name()]
def shows(name): return any(n.get_name() == name for n in inside())
def says(part): return any(part in n.get_name() for n in inside())
def said(): return [n.get_name() for n in inside()][-30:]
def ended(p): return wait(lambda: p.poll() is not None, 6)
owner = subprocess.run(["busctl", "--user", "status", "org.gnome.keyring.SystemPrompter"], capture_output=True, text=True).stdout
check("the shell answers for the keyring", "larkspur-shell" in owner, owner[:200])

daemon = ring(); p = tool("store", "--label=a", "what", "test", say="gold")
check("a new keyring wants a password", wait(lambda: shows("Once More"), 8), said()); time.sleep(0.5); shot("01-new")
type_text("river"); key(e.KEY_TAB); type_text("rivet"); key(e.KEY_ENTER); check("twice the same", wait(lambda: says("not the same")), said()); shot("02-different")
type_text("river"); key(e.KEY_ENTER); check("then it is made", ended(p) and p.returncode == 0, p.poll()); check("and the window goes", wait(lambda: not shows("Once More")), said())
p = tool("lookup", "what", "test"); check("what was kept is there", ended(p) and p.stdout.read() == "gold")

daemon.terminate(); daemon.wait(); daemon = ring(); p = tool("lookup", "what", "test")
check("a closed one asks", wait(lambda: shows("Password"), 8), said()); time.sleep(0.5); shot("03-open")
type_text("wrong"); key(e.KEY_ENTER); time.sleep(0.8); check("until it is right", p.poll() is None and shows("Password"), said()); shot("04-wrong")
type_text("river"); key(e.KEY_ENTER); check("and gives what it has", ended(p) and p.stdout.read() == "gold"); check("the window goes again", wait(lambda: not shows("Password")), said())

daemon.terminate(); daemon.wait(); daemon = ring(); p = tool("lookup", "what", "test"); wait(lambda: shows("Password"), 8); time.sleep(0.4); key(e.KEY_ESC)
check("one can say no", ended(p) and p.stdout.read() == "" and wait(lambda: not shows("Password")), said())
p = tool("lookup", "what", "test"); check("and is asked again the next time", wait(lambda: shows("Password"), 8), said()); p.kill(); daemon.terminate(); daemon.wait(); check("who asked went away", wait(lambda: not shows("Password"), 8), said())
finish()

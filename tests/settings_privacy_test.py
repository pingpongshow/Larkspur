#!/usr/bin/env python3
"""Privacy & Security: who may use the camera and the microphone. SHELL_BAR=1 STATUS=1."""
from settings_rig import *
def has(text): return any(text in t for t in texts())
def store(*a): return subprocess.run(["gdbus", "call", "--session", "--dest", "org.freedesktop.impl.portal.PermissionStore", "--object-path", "/org/freedesktop/impl/portal/PermissionStore", "--method", "org.freedesktop.impl.portal.PermissionStore." + a[0], *a[1:]], capture_output=True, text=True).stdout
before = {d: store("Lookup", "devices", d) for d in ("camera", "microphone")}
# Only an app of our own invention, so that what is there stays.
APP = "org.larkspur.TextEditor"
store("DeletePermission", "devices", "camera", APP); store("DeletePermission", "devices", "microphone", APP)
start_settings("privacy"); check("the page is there without an encrypted disk", wait(lambda: has("Camera"), 8), texts()); settle(); shot("1-none")
store("SetPermission", "devices", "true", "camera", APP, "['yes']"); label = "Text Editor may use the camera"
check("an app appears when it has asked", wait(lambda: has(label), 5), texts()); settle(); shot("2-allowed")
do(label); check("switching it off reaches the store", wait(lambda: "'no'" in store("GetPermission", "devices", "camera", APP), 5), store("GetPermission", "devices", "camera", APP)); pump(0.6); shot("3-off")
do(label); check("and on again", wait(lambda: "'yes'" in store("GetPermission", "devices", "camera", APP), 5))
store("DeletePermission", "devices", "camera", APP); check("it goes when it is forgotten", wait(lambda: not has(label), 5))
finish()

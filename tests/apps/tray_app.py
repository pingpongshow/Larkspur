#!/usr/bin/env python3
"""An app that puts an icon beside the clock, and one that plays music, as a test tells it on its input."""
import sys
import dbus, dbus.service, dbus.mainloop.glib
from gi.repository import GLib
dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)
bus = dbus.SessionBus(); PROPS = "org.freedesktop.DBus.Properties"; ITEM = "org.kde.StatusNotifierItem"; MENU = "com.canonical.dbusmenu"; PLAYER = "org.mpris.MediaPlayer2.Player"
def say(*a): print(*a, flush=True)
def V(**v): return dbus.Dictionary(v, signature="sv")
class Thing(dbus.service.Object):
    def __init__(self, path, interface, **values): super().__init__(bus, path); self.interface = interface; self.values = values
    @dbus.service.method(PROPS, in_signature="ss", out_signature="v")
    def Get(self, i, k): return self.values[k]
    @dbus.service.method(PROPS, in_signature="s", out_signature="a{sv}")
    def GetAll(self, i): return V(**self.values)
    @dbus.service.signal(PROPS, signature="sa{sv}as")
    def PropertiesChanged(self, i, v, gone): pass
def ball(size, r, g, b):
    out = bytearray()
    for y in range(size):
        for x in range(size): out += bytes([255 if (x - size / 2 + .5) ** 2 + (y - size / 2 + .5) ** 2 < (size / 2) ** 2 else 0, r, g, b])
    return dbus.Array([dbus.Struct((dbus.Int32(size), dbus.Int32(size), dbus.ByteArray(bytes(out))), signature=None)], signature="(iiay)")
class Item(Thing):
    @dbus.service.method(ITEM, in_signature="ii")
    def Activate(self, x, y):
        if self.values.get("Refuses"): raise dbus.DBusException("no", name="org.freedesktop.DBus.Error.UnknownMethod")
        say("activate")
    @dbus.service.method(ITEM, in_signature="s")
    def ProvideXdgActivationToken(self, t): say("token", bool(t))
    @dbus.service.method(ITEM, in_signature="is")
    def Scroll(self, by, way): say("scroll", by, way)
    @dbus.service.signal(ITEM)
    def NewIcon(self): pass
    @dbus.service.signal(ITEM, signature="s")
    def NewStatus(self, s): pass
class Menu(Thing):
    labels = {1: "Show Cloud", 2: "Pause Syncing", 3: "Quit Cloud"}
    @dbus.service.method(MENU, in_signature="iias", out_signature="u(ia{sv}av)")
    def GetLayout(self, root, depth, names):
        def node(i, v, kids=()): return dbus.Struct((dbus.Int32(i), V(**v), dbus.Array(kids, signature="v")), signature="ia{sv}av")
        kids = [node(i, {"label": t}) for i, t in self.labels.items()] if root == 0 else []
        return dbus.UInt32(1), node(root, {"children-display": "submenu"} if root == 0 else {}, kids)
    @dbus.service.method(MENU, in_signature="isvu")
    def Event(self, i, kind, data, when):
        if kind == "clicked": say("chose", self.labels[int(i)])
    @dbus.service.method(MENU, in_signature="i", out_signature="b")
    def AboutToShow(self, i): return False
class Player(Thing):
    def play(self, on): self.values["PlaybackStatus"] = "Playing" if on else "Paused"; self.PropertiesChanged(PLAYER, V(PlaybackStatus=self.values["PlaybackStatus"]), dbus.Array([], signature="s"))
    @dbus.service.method(PLAYER)
    def PlayPause(self): say("playpause"); self.play(self.values["PlaybackStatus"] != "Playing")
    @dbus.service.method(PLAYER)
    def Next(self): say("next")
    @dbus.service.method(PLAYER)
    def Previous(self): say("previous")
item = Item("/StatusNotifierItem", ITEM, Id="cloud", Title="Cloud", Status="Active", Category="ApplicationStatus", IconName="", IconThemePath="", IconPixmap=ball(36, 40, 120, 240), Menu=dbus.ObjectPath("/menu"), ItemIsMenu=False)
menu = Menu("/menu", MENU, Version=dbus.UInt32(3), Status="normal")
def register(): bus.get_object("org.kde.StatusNotifierWatcher", "/StatusNotifierWatcher").RegisterStatusNotifierItem("/StatusNotifierItem", dbus_interface="org.kde.StatusNotifierWatcher")
def icon(r, g, b): item.values["IconPixmap"] = ball(36, r, g, b); item.NewIcon()
def status(s): item.values["Status"] = s; item.NewStatus(s)
def music(): global player, name; player = Player("/org/mpris/MediaPlayer2", PLAYER, PlaybackStatus="Playing", CanGoNext=True, CanGoPrevious=False, Metadata=V(**{"xesam:title": "Blue Hour", "xesam:artist": dbus.Array(["The Larks"], signature="s")})); name = dbus.service.BusName("org.mpris.MediaPlayer2.test", bus)
bus.watch_name_owner("org.kde.StatusNotifierWatcher", lambda owner: owner and register())
def line(f, c):
    text = f.readline()
    if not text: loop.quit(); return False
    eval(text, globals()); say("done"); return True
GLib.io_add_watch(sys.stdin, GLib.IO_IN | GLib.IO_HUP, line)
loop = GLib.MainLoop(); say("ready"); loop.run()

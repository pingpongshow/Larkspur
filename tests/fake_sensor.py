#!/usr/bin/env python3
"""Stands in for iio-sensor-proxy: a motion sensor whose orientation is read from a file.

Runs as root, since only root may own the name. Write normal, left-up, right-up or
bottom-up to the file given as argument to turn the pretend computer.
"""
import sys, dbus, dbus.service, dbus.mainloop.glib
from gi.repository import GLib

NAME = PATH = "net.hadess.SensorProxy"
dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)
bus = dbus.SystemBus()

class Sensor(dbus.service.Object):
    def __init__(self, file):
        super().__init__(bus, "/net/hadess/SensorProxy")
        self.file, self.way, self.claims = file, "normal", 0
        GLib.timeout_add(100, self.poll)
    def props(self):
        return {"HasAccelerometer": dbus.Boolean(True), "AccelerometerOrientation": dbus.String(self.way),
                "HasAmbientLight": dbus.Boolean(False), "HasProximity": dbus.Boolean(False)}
    @dbus.service.method("org.freedesktop.DBus.Properties", in_signature="ss", out_signature="v")
    def Get(self, interface, name): return self.props()[name]
    @dbus.service.method("org.freedesktop.DBus.Properties", in_signature="s", out_signature="a{sv}")
    def GetAll(self, interface): return self.props()
    @dbus.service.signal("org.freedesktop.DBus.Properties", signature="sa{sv}as")
    def PropertiesChanged(self, interface, changed, gone): pass
    @dbus.service.method(NAME)
    def ClaimAccelerometer(self): self.claims += 1; print("claimed", flush=True)
    @dbus.service.method(NAME)
    def ReleaseAccelerometer(self): self.claims -= 1
    def poll(self):
        try: way = open(self.file).read().strip() or "normal"
        except OSError: way = "normal"
        if way != self.way:
            self.way = way
            self.PropertiesChanged(NAME, {"AccelerometerOrientation": dbus.String(way)}, [])
        return True

name = dbus.service.BusName(NAME, bus)
Sensor(sys.argv[1])
print("ready", flush=True)
GLib.MainLoop().run()

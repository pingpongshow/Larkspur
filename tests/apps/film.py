#!/usr/bin/env python3
"""A GTK window that asks for displays to stay on, as a film player does."""
import gi
gi.require_version("Gtk", "4.0")
from gi.repository import Gtk
app = Gtk.Application(application_id="org.example.Film")
def start(app):
    w = Gtk.ApplicationWindow(application=app, title="Film", default_width=400, default_height=240); w.present()
    app.inhibit(w, Gtk.ApplicationInhibitFlags.IDLE, "A film plays")
app.connect("activate", start); app.run()

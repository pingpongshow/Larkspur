"""A Linux window from which files can be dragged: those given as arguments."""
import sys, gi
gi.require_version("Gdk", "3.0"); gi.require_version("Gtk", "3.0")
from gi.repository import Gdk, Gtk
files = sys.argv[1:]
window = Gtk.Window(title="Files", default_width=240, default_height=160)
box = Gtk.EventBox(); box.add(Gtk.Label(label="Drag me")); window.add(box)
box.drag_source_set(Gdk.ModifierType.BUTTON1_MASK, [], Gdk.DragAction.COPY | Gdk.DragAction.MOVE)
box.drag_source_add_uri_targets()
box.connect("drag-data-get", lambda w, c, data, info, time: data.set_uris(["file://" + f for f in files]))
box.connect("drag-begin", lambda w, c: Gtk.drag_set_icon_name(c, "text-x-generic", 8, 8))
window.connect("destroy", Gtk.main_quit); window.show_all(); Gtk.main()

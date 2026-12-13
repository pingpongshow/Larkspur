"""A window with a menu bar, for menu_apps_test.py. The argument is the version of GTK."""
import sys, gi
V = sys.argv[1]
gi.require_version("Gtk", V)
from gi.repository import Gtk, Gio, GLib
def say(*a): print(*a, flush=True)
XML = """<interface><menu id="bar">
<submenu><attribute name="label">_File</attribute>
 <section><item><attribute name="label">_New</attribute><attribute name="action">app.new</attribute><attribute name="accel">&lt;Primary&gt;n</attribute></item>
 <item><attribute name="label">_Print...</attribute><attribute name="action">app.print</attribute></item></section>
 <section><item><attribute name="label">_Wrap</attribute><attribute name="action">win.wrap</attribute></item></section></submenu>
<submenu><attribute name="label">_Size</attribute>
 <item><attribute name="label">Small</attribute><attribute name="action">win.size</attribute><attribute name="target">small</attribute></item>
 <item><attribute name="label">Large</attribute><attribute name="action">win.size</attribute><attribute name="target">large</attribute></item>
 <submenu><attribute name="label">More</attribute><item><attribute name="label">Deep</attribute><attribute name="action">app.deep</attribute></item></submenu></submenu>
</menu></interface>"""
class App(Gtk.Application):
    def do_startup(self):
        Gtk.Application.do_startup(self)
        for name in ("new", "deep", "print"):
            a = Gio.SimpleAction.new(name, None); a.connect("activate", lambda a, _: say(a.get_name())); a.set_enabled(name != "print"); self.add_action(a)
        self.set_menubar(Gtk.Builder.new_from_string(XML, -1).get_object("bar"))
    def do_activate(self):
        w = Gtk.ApplicationWindow(application=self, title="GTK " + V); w.set_default_size(420, 260); w.set_show_menubar(True)
        wrap = Gio.SimpleAction.new_stateful("wrap", None, GLib.Variant("b", False))
        wrap.connect("change-state", lambda a, v: (a.set_state(v), say("wrap", v.get_boolean()))); w.add_action(wrap)
        size = Gio.SimpleAction.new_stateful("size", GLib.VariantType("s"), GLib.Variant("s", "small"))
        size.connect("change-state", lambda a, v: (a.set_state(v), say("size", v.get_string()))); w.add_action(size)
        w.present()
App(application_id="org.example.Menus" + V[0]).run()

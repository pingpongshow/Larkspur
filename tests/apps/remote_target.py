"""A Linux window for remote control to act on: a long text that can be scrolled. It notes what is
typed into it in /tmp/remote-typed.txt, presses of mouse buttons in /tmp/remote-clicks.txt, and how far
it is scrolled in /tmp/remote-scrolled.txt."""
import gi
gi.require_version("Gtk", "3.0")
from gi.repository import GLib, Gtk
GLib.set_prgname("remote-target")
for f in ("typed", "clicks", "scrolled"): open(f"/tmp/remote-{f}.txt", "w").close()
def note(name, text, mode="a"):
    with open(f"/tmp/remote-{name}.txt", mode) as f: f.write(text)
window = Gtk.Window(title="Remote Target", default_width=480, default_height=320)
text = Gtk.TextView(); text.get_buffer().set_text("\n".join(f"line {n}" for n in range(1, 301)))
text.get_buffer().place_cursor(text.get_buffer().get_start_iter())
text.get_buffer().connect("insert-text", lambda b, at, s, n: note("typed", s))
text.connect("button-press-event", lambda w, ev: note("clicks", f"{ev.button}\n") and False)
scroller = Gtk.ScrolledWindow(); scroller.add(text); window.add(scroller)
scroller.get_vadjustment().connect("value-changed", lambda a: note("scrolled", f"{a.get_value():.0f}", "w"))
window.connect("destroy", Gtk.main_quit); window.show_all(); Gtk.main()

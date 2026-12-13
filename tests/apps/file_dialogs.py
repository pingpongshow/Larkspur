"""A window that asks for files, for file_dialog_test.py. Arguments: gtk3, gtk4 or qt."""
import sys
kind = sys.argv[1]
def say(*a): print(*a, flush=True)
if kind == "qt":
    from PyQt6.QtWidgets import *
    app = QApplication(sys.argv); w = QMainWindow(); w.setWindowTitle("Asking qt"); w.resize(500, 300); w.setCentralWidget(QLabel("Qt"))
    def answered(files): say("files", files)
    def ask(mode):
        def run():
            d = QFileDialog(w); w.d = d; d.setWindowTitle("Pick " + mode); d.setNameFilters(["Text files (*.txt)", "All files (*)"]); d.filesSelected.connect(answered); d.rejected.connect(lambda: say("cancelled"))
            if mode == "save": d.setAcceptMode(QFileDialog.AcceptMode.AcceptSave); d.setFileMode(QFileDialog.FileMode.AnyFile); d.selectFile("New.txt")
            else: d.setFileMode(QFileDialog.FileMode.ExistingFiles)
            d.open()
        return run
    from PyQt6.QtGui import QShortcut, QKeySequence
    QShortcut(QKeySequence("Ctrl+O"), w, ask("open")); QShortcut(QKeySequence("Ctrl+S"), w, ask("save"))
    w.show(); app.exec(); sys.exit()
import gi
V = {"gtk3": "3.0", "gtk4": "4.0"}[kind]
gi.require_version("Gtk", V); gi.require_version("Gdk", V)
from gi.repository import Gtk, Gdk, Gio, GLib
def kinds():
    text = Gtk.FileFilter(); text.set_name("Text files"); text.add_mime_type("text/plain"); every = Gtk.FileFilter(); every.set_name("All files"); every.add_pattern("*"); return text, every
class App(Gtk.Application):
    def do_activate(self):
        w = self.w = Gtk.ApplicationWindow(application=self, title="Asking " + kind); w.set_default_size(500, 300)
        for name, run in (("open", self.open), ("save", self.save), ("folder", self.folder)):
            a = Gio.SimpleAction.new(name, None); a.connect("activate", lambda a, _, run=run: run()); self.add_action(a)
        self.set_accels_for_action("app.open", ["<Primary>o"]); self.set_accels_for_action("app.save", ["<Primary>s"]); self.set_accels_for_action("app.folder", ["<Primary>d"])
        w.present() if V == "4.0" else w.show_all()
    def run3(self, title, action, accept, change=lambda d: None):
        d = self.d = Gtk.FileChooserNative.new(title, self.w, action, accept, None); change(d)
        d.connect("response", lambda d, r: say("files", d.get_filenames()) if r == Gtk.ResponseType.ACCEPT else say("cancelled")); d.show()
    def run4(self, title, accept, start, finish, change=lambda d: None):
        d = self.d = Gtk.FileDialog(title=title, accept_label=accept); change(d)
        def done(d, result):
            try: out = getattr(d, finish)(result); say("files", [f.get_path() for f in (out if finish == "open_multiple_finish" else [out])])
            except GLib.Error as err: say("cancelled", err.message)
        getattr(d, start)(self.w, None, done)
    def open(self):
        def change(d):
            if V == "3.0": d.set_select_multiple(True); [d.add_filter(f) for f in kinds()]
            else: l = Gio.ListStore.new(Gtk.FileFilter); [l.append(f) for f in kinds()]; d.set_filters(l)
        if V == "3.0": self.run3("Pick open", Gtk.FileChooserAction.OPEN, "_Pick", change)
        else: self.run4("Pick open", "_Pick", "open_multiple", "open_multiple_finish", change)
    def save(self):
        if V == "3.0": self.run3("Pick save", Gtk.FileChooserAction.SAVE, None, lambda d: (d.set_current_name("New.txt"), d.set_do_overwrite_confirmation(True)))
        else: self.run4("Pick save", None, "save", "save_finish", lambda d: d.set_initial_name("New.txt"))
    def folder(self):
        if V == "3.0": self.run3("Pick folder", Gtk.FileChooserAction.SELECT_FOLDER, None)
        else: self.run4("Pick folder", None, "select_folder", "select_folder_finish")
App(application_id="org.example.Asking" + V[0]).run()

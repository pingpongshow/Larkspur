"""Two windows with menu bars, for menu_apps_test.py."""
import sys
from PyQt6.QtGui import QAction, QKeySequence
from PyQt6.QtWidgets import QApplication, QMainWindow, QTextEdit
def say(*a): print(*a, flush=True)
app = QApplication(sys.argv)
def make(name):
    w = QMainWindow(); w.setWindowTitle(name); w.resize(420, 260); w.setCentralWidget(QTextEdit())
    file = w.menuBar().addMenu("&File")
    new = file.addAction("&New"); new.setShortcut(QKeySequence("Ctrl+N")); new.triggered.connect(lambda: say(name, "new"))
    file.addAction("&Print...").setEnabled(False)
    file.addSeparator()
    file.addAction("&Quit").triggered.connect(app.quit)
    view = w.menuBar().addMenu("&View")
    wrap = QAction("Word &Wrap", w, checkable=True); wrap.toggled.connect(lambda on: say(name, "wrap", on)); view.addAction(wrap)
    more = view.addMenu("&More")
    more.aboutToShow.connect(lambda: more.isEmpty() and [more.addAction(f"Late {i}").triggered.connect(lambda _, i=i: say(name, "late", i)) for i in range(3)])
    tools = w.menuBar().addMenu(name)
    tools.addAction("Where").triggered.connect(lambda: say(name, "where"))
    w.show(); return w
first = make("First"); second = make("Second")
app.exec()

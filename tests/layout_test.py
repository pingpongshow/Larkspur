#!/usr/bin/env python3
"""Accents and non-Latin keyboards. LAYOUT is intl or ru."""
import os
from rig import *

x, y, *_ = windows()[-1]
def name(): return value("name: ")
click(x + 130, y + 154); time.sleep(0.2)
if os.environ["LAYOUT"] == "intl":
    key(e.KEY_APOSTROPHE); time.sleep(0.05); key(e.KEY_E); check("dead accent joins the next letter", name() == "é", name())
    key(SHIFT, e.KEY_GRAVE); key(e.KEY_N); check("a second accent", name() == "éñ", name())
    key(e.KEY_BACKSPACE); check("backspace removes the whole letter", name() == "é", name())
    key(e.KEY_APOSTROPHE); key(e.KEY_SPACE); check("accent then space gives the mark", name() == "é'", name())
else:
    type_text("ghbdtn"); check("Russian letters", name() == "привет", name())
    key(CMD, e.KEY_A); key(CMD, e.KEY_C); key(CMD, e.KEY_RIGHT); key(CMD, e.KEY_V)
    check("Cmd shortcuts use the Latin letter on the key", name() == "приветпривет", name())
    key(ALT, e.KEY_BACKSPACE); check("word deletion", name() == "", name())
    key(CMD, e.KEY_M); settle(); check("server shortcuts too", windows()[-1][4] == "minimized", windows())
shot("layout")
finish()

#!/usr/bin/env python3
"""Types Chinese through a real input method (fcitx5 with Pinyin).

Run with LARKSPUR_INPUT_METHOD=fcitx5, as image/dev-vm/test-input-method.sh does.
"""
import os, subprocess
from rig import *

def name(): return value("name: ")
x, y, *_ = windows()[-1]
time.sleep(2)  # fcitx5 starts in its own time.
click(x + 130, y + 154); time.sleep(0.3)
type_text("abc"); check("plain typing passes through", name() == "abc", name())
key(CMD, e.KEY_A); key(e.KEY_BACKSPACE)
key(CTRL, e.KEY_SPACE); time.sleep(0.3)  # fcitx5's shortcut for Chinese
type_text("nihao"); time.sleep(0.6)
check("text being composed is not reported yet", name() == "", name())
shot("1-composing")
key(e.KEY_SPACE); time.sleep(0.3)
check("space accepts the first candidate", name() == "你好", name())
type_text("shijie"); time.sleep(0.4); key(e.KEY_SPACE); time.sleep(0.2)
check("and the next word follows it", name() == "你好世界", name())
key(CMD, e.KEY_Z); check("undo removes one word", name() == "你好", name())
type_text("zhong"); time.sleep(0.3); key(e.KEY_ESC); time.sleep(0.3)
check("Escape cancels without a trace", name() == "你好", name())
shot("2-cancelled")
type_text("wo"); time.sleep(0.4); w = windows()[-1]
drag((x + 300, y + 18), (x + 300 + 200, y + 18 + 330)); time.sleep(0.4)
shot("3-near-the-bottom")
key(e.KEY_SPACE); time.sleep(0.3); check("still composing after a drag", name() == "你好我", name())
x, y, *_ = windows()[-1]
click(x + 130, y + 192); time.sleep(0.2); type_text("nihao"); time.sleep(0.4)
check("passwords bypass the input method", value("password length: ") == "5", value("password length: "))
shot("4-password")

# Another program must not be able to pose as the input method and read keys.
env = {**os.environ, "WAYLAND_DISPLAY": mdbg.display()}
info = subprocess.run(["wayland-info"], env=env, capture_output=True, text=True).stdout
check("apps are offered text input", "zwp_text_input_manager_v3" in info)
check("but not the input method interface", info and "zwp_input_method" not in info and "virtual_keyboard" not in info)
finish()

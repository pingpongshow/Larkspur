#!/usr/bin/env python3
"""Resizes a window many times and checks that it always ends at the right size."""
from rig import *
import random

random.seed(7)
stuck = ignored = 0
ROUNDS = 60
for i in range(ROUNDS):
    x, y, w, h = windows()[-1][:4]
    want = (random.randint(340, 1000), random.randint(360, 760))
    drag((x + w - 2, y + h - 2), (x + want[0] - 2, y + want[1] - 2), seconds=random.choice((0.1, 0.25, 0.4)))
    got = windows()[-1][2:4]
    if near(got, want): continue
    # A stalled app can ask to be resized after a quick drag is already over;
    # it is then refused. Ending up part of the way there is never right.
    ignored += near(got, (w, h)); stuck += not near(got, (w, h))
    print("round", i, "from", (w, h), "wanted", want, "got", got)
check("no resize stops half way", stuck == 0, stuck)
check(f"all {ROUNDS} drags resize the window", ignored == 0, ignored)
for i in range(12):
    key(CTRL, CMD, e.KEY_F) if i % 3 == 0 else key(CMD, e.KEY_M) if i % 3 == 1 else click(WIDTH / 2, HEIGHT - 48)
    time.sleep(random.random() * 0.3)
settle(); check("still answers after rapid switching", windows() != [] and settle(), windows())
finish()

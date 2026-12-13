"""A pretend trackpad, so that gestures can be tested without one."""
import math, time
from evdev import AbsInfo, UInput, ecodes as e

W, H, RES = 3000, 2000, 25  # 12 cm wide, 8 cm high; units a millimetre.
MM = RES

class Trackpad:
    def __init__(self):
        axis = lambda top: AbsInfo(0, 0, top, 0, 0, RES)
        self.ui = UInput({
            e.EV_KEY: [e.BTN_LEFT, e.BTN_TOUCH, e.BTN_TOOL_FINGER, e.BTN_TOOL_DOUBLETAP, e.BTN_TOOL_TRIPLETAP, e.BTN_TOOL_QUADTAP],
            e.EV_ABS: [(e.ABS_X, axis(W)), (e.ABS_Y, axis(H)), (e.ABS_MT_SLOT, AbsInfo(0, 0, 4, 0, 0, 0)),
                       (e.ABS_MT_TRACKING_ID, AbsInfo(0, 0, 65535, 0, 0, 0)),
                       (e.ABS_MT_POSITION_X, axis(W)), (e.ABS_MT_POSITION_Y, axis(H))],
        }, name="larkspur-test-trackpad", input_props=[e.INPUT_PROP_POINTER, e.INPUT_PROP_BUTTONPAD])
        self.next_id = 1
        self.down = 0
        time.sleep(0.8)

    def touch(self, points):
        """Where the fingers are now; none lifts them."""
        abs_ = lambda code, v: self.ui.write(e.EV_ABS, code, int(round(v)))
        for slot in range(max(len(points), self.down)):
            abs_(e.ABS_MT_SLOT, slot)
            if slot < len(points):
                if slot >= self.down:
                    abs_(e.ABS_MT_TRACKING_ID, self.next_id); self.next_id += 1
                abs_(e.ABS_MT_POSITION_X, points[slot][0]); abs_(e.ABS_MT_POSITION_Y, points[slot][1])
            else:
                abs_(e.ABS_MT_TRACKING_ID, -1)
        if points: abs_(e.ABS_X, points[0][0]); abs_(e.ABS_Y, points[0][1])
        if len(points) != self.down:
            self.ui.write(e.EV_KEY, e.BTN_TOUCH, int(bool(points)))
            for n, tool in ((1, e.BTN_TOOL_FINGER), (2, e.BTN_TOOL_DOUBLETAP), (3, e.BTN_TOOL_TRIPLETAP), (4, e.BTN_TOOL_QUADTAP)):
                self.ui.write(e.EV_KEY, tool, int(len(points) == n))
        self.down = len(points)
        self.ui.syn()

    def swipe(self, dx, dy, seconds=0.3, rest=0.0, lift=True, hz=125, fingers=2):
        """Fingers move this many millimetres at an even speed."""
        x, y = W / 2 - dx * MM / 2, H / 2 - dy * MM / 2
        pair = lambda: [(x + 500 * (i - (fingers - 1) / 2), y) for i in range(fingers)]
        self.touch(pair()); time.sleep(0.02)
        steps = max(2, int(seconds * hz))
        for _ in range(steps):
            x += dx * MM / steps; y += dy * MM / steps
            self.touch(pair()); time.sleep(1 / hz)
        if rest: time.sleep(rest)
        if lift: self.touch([])

    def rest(self, seconds):
        self.touch([(W / 2 - 250, H / 2), (W / 2 + 250, H / 2)]); time.sleep(seconds); self.touch([])

    def spread(self, start, end, seconds=0.4, hz=125):
        """Four fingers, at these distances from their middle in millimetres."""
        steps = int(seconds * hz)
        for i in range(steps + 1):
            d = (start + (end - start) * i / steps) * MM
            self.touch([(W / 2 + x * d, H / 2 + y * d) for x, y in ((-1, .5), (-.5, -.6), (.5, -.6), (1, .5))]); time.sleep(1 / hz)
        self.touch([])

    def pinch(self, start, end, seconds=0.4, hz=125):
        steps = int(seconds * hz)
        for i in range(steps + 1):
            d = (start + (end - start) * i / steps) * MM / 2
            self.touch([(W / 2 - d, H / 2 - d * 0.4), (W / 2 + d, H / 2 + d * 0.4)]); time.sleep(1 / hz)
        self.touch([])

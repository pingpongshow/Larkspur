"""A pretend touch screen over the whole main screen, so that touch can be tested
without one, and a pretend switch that says the keyboard was folded away."""
import math, time
from evdev import AbsInfo, UInput, ecodes as e

RANGE = 32767

class Touchscreen:
    def __init__(self, width, height):
        self.width, self.height = width, height
        axis = AbsInfo(0, 0, RANGE, 0, 0, 0)
        self.ui = UInput({
            e.EV_KEY: [e.BTN_TOUCH],
            e.EV_ABS: [(e.ABS_X, axis), (e.ABS_Y, axis), (e.ABS_MT_SLOT, AbsInfo(0, 0, 9, 0, 0, 0)),
                       (e.ABS_MT_TRACKING_ID, AbsInfo(0, 0, 65535, 0, 0, 0)),
                       (e.ABS_MT_POSITION_X, axis), (e.ABS_MT_POSITION_Y, axis)],
        }, name="larkspur-test-touchscreen", input_props=[e.INPUT_PROP_DIRECT])
        self.next_id = 1
        self.down = 0
        time.sleep(0.8)

    def touch(self, points):
        """Where the fingers are now, in points on the screen; none lifts them all."""
        put = lambda code, v: self.ui.write(e.EV_ABS, code, int(round(v)))
        sx = lambda x: x * RANGE / self.width
        sy = lambda y: y * RANGE / self.height
        for slot in range(max(len(points), self.down)):
            put(e.ABS_MT_SLOT, slot)
            if slot < len(points):
                if slot >= self.down:
                    put(e.ABS_MT_TRACKING_ID, self.next_id); self.next_id += 1
                put(e.ABS_MT_POSITION_X, sx(points[slot][0])); put(e.ABS_MT_POSITION_Y, sy(points[slot][1]))
            else:
                put(e.ABS_MT_TRACKING_ID, -1)
        if points:
            put(e.ABS_X, sx(points[0][0])); put(e.ABS_Y, sy(points[0][1]))
        if bool(points) != bool(self.down):
            self.ui.write(e.EV_KEY, e.BTN_TOUCH, int(bool(points)))
        self.down = len(points)
        self.ui.syn()

    def tap(self, x, y, hold=0.06):
        self.touch([(x, y)]); time.sleep(hold); self.touch([]); time.sleep(0.12)

    def double_tap(self, x, y):
        self.touch([(x, y)]); time.sleep(0.05); self.touch([]); time.sleep(0.08)
        self.touch([(x, y)]); time.sleep(0.05); self.touch([]); time.sleep(0.15)

    def hold(self, x, y, seconds=0.8, lift=True):
        self.touch([(x, y)]); time.sleep(seconds)
        if lift: self.touch([]); time.sleep(0.15)

    def swipe(self, a, b, seconds=0.3, hz=120, rest=0.0, lift=True, fingers=1, apart=60):
        """Fingers move in a straight line at an even speed, side by side if more than one."""
        steps = max(2, int(seconds * hz))
        def at(t):
            x, y = a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t
            return [(x + apart * (i - (fingers - 1) / 2), y) for i in range(fingers)]
        self.touch(at(0)); time.sleep(1 / hz)
        for i in range(1, steps + 1):
            self.touch(at(i / steps)); time.sleep(1 / hz)
        if rest: time.sleep(rest)
        if lift: self.touch([]); time.sleep(0.1)

    def pinch(self, center, start, end, seconds=0.4, hz=120, turn=0.0):
        """Two fingers, from `start` to `end` points apart, turning by `turn` degrees."""
        steps = max(2, int(seconds * hz))
        for i in range(steps + 1):
            t = i / steps
            d = (start + (end - start) * t) / 2
            angle = math.radians(turn * t)
            dx, dy = d * math.cos(angle), d * math.sin(angle)
            self.touch([(center[0] - dx, center[1] - dy), (center[0] + dx, center[1] + dy)]); time.sleep(1 / hz)
        self.touch([]); time.sleep(0.15)

    def two_finger_tap(self, x, y):
        self.touch([(x - 30, y), (x + 30, y)]); time.sleep(0.08); self.touch([]); time.sleep(0.2)


class TabletSwitch:
    """The switch of a computer whose keyboard folds away or comes off."""
    def __init__(self):
        self.ui = UInput({e.EV_SW: [e.SW_TABLET_MODE]}, name="larkspur-test-tablet-switch")
        time.sleep(0.6)

    def set(self, on):
        self.ui.write(e.EV_SW, e.SW_TABLET_MODE, int(on)); self.ui.syn(); time.sleep(0.3)


class Pen:
    """A pretend pen over the whole main screen, as Surface computers have."""
    def __init__(self, width, height):
        self.width, self.height = width, height
        # libinput takes a tablet only with a size: 10 units a millimetre.
        axis = AbsInfo(0, 0, RANGE, 0, 0, 10)
        self.ui = UInput({
            e.EV_KEY: [e.BTN_TOOL_PEN, e.BTN_TOUCH, e.BTN_STYLUS],
            e.EV_ABS: [(e.ABS_X, axis), (e.ABS_Y, axis), (e.ABS_PRESSURE, AbsInfo(0, 0, 4095, 0, 0, 0))],
        }, name="larkspur-test-pen", input_props=[e.INPUT_PROP_DIRECT])
        time.sleep(0.8)

    def _at(self, x, y, pressure=0):
        self.ui.write(e.EV_ABS, e.ABS_X, int(x * RANGE / self.width))
        self.ui.write(e.EV_ABS, e.ABS_Y, int(y * RANGE / self.height))
        self.ui.write(e.EV_ABS, e.ABS_PRESSURE, pressure)

    def hover(self, x, y):
        """Brings it near the screen, or moves it there."""
        self._at(x, y); self.ui.write(e.EV_KEY, e.BTN_TOOL_PEN, 1); self.ui.syn(); time.sleep(0.03)

    def leave(self):
        self.ui.write(e.EV_KEY, e.BTN_TOOL_PEN, 0); self.ui.syn(); time.sleep(0.1)

    def tap(self, x, y):
        self.hover(x, y)
        self._at(x + 0.5, y, 2000); self.ui.write(e.EV_KEY, e.BTN_TOUCH, 1); self.ui.syn(); time.sleep(0.06)
        self._at(x, y, 0); self.ui.write(e.EV_KEY, e.BTN_TOUCH, 0); self.ui.syn(); time.sleep(0.12)

    def press_button(self, x, y):
        """Presses the button on its side while it hovers. libinput takes a pen that sends nothing
        for 50 ms as gone, as real ones keep telling where they are."""
        self.hover(x, y)
        self._at(x + 0.5, y); self.ui.write(e.EV_KEY, e.BTN_STYLUS, 1); self.ui.syn(); time.sleep(0.02)
        self._at(x, y); self.ui.write(e.EV_KEY, e.BTN_STYLUS, 0); self.ui.syn(); time.sleep(0.15)

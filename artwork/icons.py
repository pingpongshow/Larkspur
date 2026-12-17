#!/usr/bin/env python3
"""Draws Larkspur's icons: icons.py DIRECTORY writes a freedesktop icon theme there.

Every icon is original. All are drawn on a square of 100 by 100, with light from
above: a soft shadow below, a body, and a thin bright edge on top. Apps keep the
icons they bring; these are for what has none, for places and kinds of files,
and for apps of our own.
"""
import math, os, sys

# --- Building blocks

class Icon:
    """Collects shapes, and the gradients and filters they use."""
    def __init__(self): self.defs, self.out, self.n = [], [], 0
    def name(self): self.n += 1; return f"d{self.n}"

    def gradient(self, *colors, angle=90):
        """A fill from the first colour (top) to the last. A colour may be ("#hex", opacity)."""
        i, stops = self.name(), ""
        for k, c in enumerate(colors):
            c, a = c if isinstance(c, tuple) else (c, 1)
            stops += f'<stop offset="{k / (len(colors) - 1):.3g}" stop-color="{c}" stop-opacity="{a}"/>'
        dx, dy = math.cos(math.radians(angle)) / 2, math.sin(math.radians(angle)) / 2
        self.defs.append(f'<linearGradient id="{i}" x1="{.5 - dx:.3f}" y1="{.5 - dy:.3f}" x2="{.5 + dx:.3f}" y2="{.5 + dy:.3f}">{stops}</linearGradient>')
        return f"url(#{i})"
    def glow(self, inner, outer, cx=.5, cy=.5, r=.5):
        i = self.name(); (a, p), (b, q) = [(c if isinstance(c, tuple) else (c, 1)) for c in (inner, outer)]
        self.defs.append(f'<radialGradient id="{i}" cx="{cx}" cy="{cy}" r="{r}"><stop offset="0" stop-color="{a}" stop-opacity="{p}"/><stop offset="1" stop-color="{b}" stop-opacity="{q}"/></radialGradient>')
        return f"url(#{i})"
    def blur(self, amount):
        i = self.name()
        self.defs.append(f'<filter id="{i}" x="-50%" y="-50%" width="200%" height="200%"><feGaussianBlur stdDeviation="{amount}"/></filter>')
        return f"url(#{i})"
    def clip(self, shape):
        i = self.name(); self.defs.append(f'<clipPath id="{i}">{shape}</clipPath>'); return f"url(#{i})"

    def add(self, *shapes): self.out += shapes; return self
    def path(self, d, fill="none", **more): return self.add(path(d, fill, **more))
    def rect(self, x, y, w, h, r=0, fill="none", **more): return self.add(rect(x, y, w, h, r, fill, **more))
    def circle(self, x, y, r, fill="none", **more): return self.add(circle(x, y, r, fill, **more))
    def line(self, d, color, width, **more): return self.path(d, "none", stroke=color, stroke_width=width, stroke_linecap="round", stroke_linejoin="round", **more)
    def text(self, s, x, y, size, fill, weight=700, **more):
        return self.add(f'<text x="{x}" y="{y}" font-family="Inter" font-size="{size}" font-weight="{weight}" text-anchor="middle" fill="{fill}"{extra(more)}>{s}</text>')
    def shadow(self, shape, blur=2.4, dy=1.6, opacity=.3):
        """Below what comes next. `shape` is a function that takes a fill."""
        return self.add(f'<g transform="translate(0 {dy})" opacity="{opacity}" filter="{self.blur(blur)}">{shape("#000")}</g>')
    def cut(self, clip, *shapes): return self.add(f'<g clip-path="{self.clip(clip)}">{"".join(shapes)}</g>')
    def svg(self):
        return f'<svg xmlns="http://www.w3.org/2000/svg" width="100" height="100" viewBox="0 0 100 100"><defs>{"".join(self.defs)}</defs>{"".join(self.out)}</svg>\n'

def extra(more): return "".join(f' {k.replace("_", "-")}="{v}"' for k, v in more.items())
def path(d, fill="none", **more): return f'<path d="{d}" fill="{fill}"{extra(more)}/>'
def rect(x, y, w, h, r=0, fill="none", **more): return f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{r}" fill="{fill}"{extra(more)}/>'
def circle(x, y, r, fill="none", **more): return f'<circle cx="{x}" cy="{y}" r="{r}" fill="{fill}"{extra(more)}/>'
def at(x, y, s, shapes, turn=0): return f'<g transform="translate({x} {y}) rotate({turn}) scale({s})">{shapes}</g>'

# The body of an app's icon. The rest of the square is room for its shadow.
BODY = (8, 7, 84, 84, 19)

def tile(*colors, angle=90):
    i = Icon()
    i.shadow(lambda fill: rect(*BODY, fill), blur=2.5, dy=2, opacity=.34)
    i.rect(*BODY, i.gradient(*colors, angle=angle))
    return i
def finish(i):
    """The edge that catches the light."""
    x, y, w, h, r = BODY
    return i.rect(x + .5, y + .5, w - 1, h - 1, r - .5, stroke=i.gradient(("#fff", .55), ("#fff", .08), ("#fff", .0), ("#000", .12)), stroke_width=1)

def petals(n, d, fill, **more): return "".join(f'<g transform="rotate({k * 360 / n})">{path(d, fill, **more)}</g>' for k in range(n))

# --- Apps

def files():
    i = tile("#8FD0F7", "#3F8DE0")
    back = "M22 34 A5 5 0 0 1 27 29 H41 C43.5 29 44.5 30 46 32 L48 35 H73 A5 5 0 0 1 78 40 V66 H22 Z"
    i.shadow(lambda f: path(back, f), opacity=.22)
    i.path(back, i.gradient("#2A6CBF", "#1F59A8"))
    for x, y, t, c in ((30, 38, -5, "#F4F7FB"), (34, 41, 3, "#FFFFFF")):
        i.add(f'<g transform="rotate({t} 50 50)">' + rect(x, y, 36, 26, 2.5, c) + rect(x + 5, y + 5, 18, 2, 1, "#C5D0DE") + rect(x + 5, y + 10, 25, 2, 1, "#DCE3EC") + "</g>")
    front = "M18.5 52 A5 5 0 0 1 23.5 46.5 H76.5 A5 5 0 0 1 81.5 52 L78.5 69.5 A6 6 0 0 1 72.5 74.5 H27.5 A6 6 0 0 1 21.5 69.5 Z"
    i.shadow(lambda f: path(front, f), blur=1.8, dy=-.4, opacity=.25)
    i.path(front, i.gradient("#FFFFFF", "#D3E8FB"))
    return finish(i)

def terminal():
    i = tile("#4A5164", "#1C202B")
    i.rect(14, 13, 72, 72, 13, i.gradient("#12151D", "#20242F"))
    i.rect(14.4, 13.4, 71.2, 71.2, 12.6, stroke="#000", stroke_width=.8, stroke_opacity=.45)
    i.line("M27 33 L38 43 L27 53", "#8BE3B4", 5.2)
    i.rect(43, 50, 20, 5.2, 2.6, "#F0F3F8")
    return finish(i)

def editor():
    i = tile("#FFFFFF", "#E7EAF1")
    i.rect(8, 7, 84, 84, 19, i.gradient(("#FFB65C", .0), ("#FFB65C", .0)))
    i.cut(rect(*BODY), rect(8, 7, 84, 19, 0, i.gradient("#8A7BF0", "#6E5CDB")), rect(8, 26, 84, .9, 0, "#000", fill_opacity=.12))
    for k, w in enumerate((56, 48, 60, 30)): i.rect(20, 37 + k * 11, w, 3.6, 1.8, "#AEB6C6" if k else "#8891A5")
    def pen(fill, tip="#000", wood="#000", end="#000"):
        return f'<g transform="translate(51 72) rotate(-45)">{path("M0 0 L9 -5 V5 Z", wood)}{path("M0 0 L3.6 -2 V2 Z", tip)}{rect(9, -5, 30, 10, 0, fill)}{path("M39 -5 H43 A3 3 0 0 1 46 -2 V2 A3 3 0 0 1 43 5 H39 Z", end)}</g>'
    i.shadow(lambda f: pen(f), blur=1.6, dy=2, opacity=.32)
    i.add(pen(i.gradient("#FFD36B", "#F5A52B"), "#3A3F4C", "#F6DDB8", "#F08A8F"))
    return finish(i)

def settings():
    i = tile("#A9B2C3", "#5F6A80")
    # Three sliders, because that is what one does there.
    for y, x in ((31, 60), (49, 38), (67, 66)):
        i.rect(22, y - 3, 56, 6, 3, "#39424F", fill_opacity=.55)
        i.rect(22, y - 3, x - 22, 6, 3, i.gradient("#FFFFFF", "#DDE5F3"))
        i.shadow(lambda f: circle(x, y, 8.6, f), blur=1.3, dy=1.2, opacity=.4)
        i.circle(x, y, 8.6, i.gradient("#FFFFFF", "#E2E7F0"))
        i.circle(x, y, 3, "#8B7CF0")
    return finish(i)

def browser():
    i = tile("#FFFFFF", "#E4EAF4")
    i.shadow(lambda f: circle(50, 49, 32, f), blur=2, dy=1.5, opacity=.28)
    i.circle(50, 49, 32, i.gradient("#6FE0D2", "#2F9FE0", "#4668D8"))
    grid = "".join(f'<ellipse cx="50" cy="49" rx="{rx}" ry="32" fill="none" stroke="#fff" stroke-width="1.6" stroke-opacity=".55"/>' for rx in (12, 24))
    grid += path("M18 49 H82 M22 33 H78 M22 65 H78", stroke="#fff", stroke_width=1.6, stroke_opacity=.55)
    i.cut(circle(50, 49, 32), grid)
    # A paper plane on its way round.
    plane = "M74 26 L33 45 L46 52 L51 67 Z"
    i.shadow(lambda f: path(plane, f), blur=1.6, dy=2, opacity=.4)
    i.path(plane, "#FFFFFF").path("M74 26 L46 52 L51 67 Z", "#D5E3F6").path("M74 26 L46 52 L48.4 59.2 Z", "#A9C2E4")
    return finish(i)

def calendar():
    i = tile("#FFFFFF", "#EEF0F5")
    i.cut(rect(*BODY), rect(8, 7, 84, 23, 0, i.gradient("#8C7BF2", "#6853DA")), rect(8, 30, 84, 1, 0, "#000", fill_opacity=.10))
    for x in (31, 69): i.rect(x - 2.6, 13, 5.2, 11, 2.6, "#FFFFFF", fill_opacity=.92)
    for row in range(3):
        for col in range(5):
            n, x, y = row * 5 + col, 23 + col * 13.5, 43 + row * 14.5
            if n == 7: i.circle(x, y, 6.6, i.gradient("#FF9A7B", "#EE5D6C"))
            else: i.rect(x - 3.6, y - 3.6, 7.2, 7.2, 2.4, "#C7CDD9" if n not in (0, 14) else "#E4E7ED")
    return finish(i)

def calendar_page():
    """Our calendar shows today's date, which is written onto this when it is shown."""
    i = tile("#FFFFFF", "#EEF0F5")
    i.cut(rect(*BODY), rect(8, 7, 84, 25, 0, i.gradient("#8C7BF2", "#6853DA")), rect(8, 32, 84, 1, 0, "#000", fill_opacity=.10))
    return finish(i)

def reminders():
    i = tile("#FFFFFF", "#EEF0F5")
    for row, (a, b) in enumerate((("#FFB35C", "#F0801F"), ("#63B4FF", "#2B7BE4"), ("#72D69A", "#2BA262"))):
        y = 28 + row * 21
        i.shadow(lambda f, y=y: circle(27, y, 7.2, f), opacity=.18).circle(27, y, 7.2, i.gradient(a, b))
        if row == 0: i.line(f"M23.6 {y + .2}l2.5 2.6 4.400-5.200", "#FFFFFF", 2.3)
        else: i.circle(27, y, 4, "#FFFFFF")
        i.rect(42, y - 3, 38 - row * 6, 6, 3, "#C7CDD9" if row else "#DDE1E9")
    return finish(i)

def calculator():
    i = tile("#F9FAFC", "#D9DEE8")
    i.shadow(lambda f: rect(17, 16, 66, 20, 6, f), blur=1.2, dy=.8, opacity=.25).rect(17, 16, 66, 20, 6, i.gradient("#39405A", "#4D5675"))
    i.rect(57, 24, 18, 4, 2, "#BFF2DC")
    signs = ("M-4 0 H4 M0 -4 V4", "M-4 0 H4", "M-3.200 -3.200 L3.200 3.200 M3.200 -3.200 L-3.200 3.200", "M-4 -2.300 H4 M-4 2.300 H4")
    for k, d in enumerate(signs):
        x, y = 17 + k % 2 * 34.5, 41.5 + k // 2 * 22
        i.shadow(lambda f: rect(x, y, 31.5, 19, 6, f), blur=1, dy=.9, opacity=.22)
        i.rect(x, y, 31.5, 19, 6, i.gradient("#9487F4", "#6653D8") if k == 3 else i.gradient("#FFFFFF", "#EEF1F6"))
        i.add(f'<g transform="translate({x + 15.75} {y + 9.5})">' + path(d, stroke="#FFFFFF" if k == 3 else "#5D6880", stroke_width=2.9, stroke_linecap="round") + "</g>")
    return finish(i)

def music():
    i = tile("#B795FF", "#6C47DC")
    i.circle(50, 49, 33, i.glow(("#fff", .22), ("#fff", .0)))
    note = path("M41 30 L69 24 V58", "none", stroke="{}", stroke_width=5.2, stroke_linejoin="round", stroke_linecap="round") + path("M41 30 V64", "none", stroke="{}", stroke_width=5.2, stroke_linecap="round") + \
        path("M41 30 L69 24 V32.5 L41 38.5 Z", "{}") + '<ellipse cx="34.8" cy="65" rx="8.8" ry="6.8" transform="rotate(-18 34.8 65)" fill="{}"/><ellipse cx="62.8" cy="59" rx="8.8" ry="6.8" transform="rotate(-18 62.8 59)" fill="{}"/>'
    i.shadow(lambda f: note.replace("{}", f), blur=1.8, opacity=.35).add(note.replace("{}", "#FFFFFF"))
    return finish(i)

def video():
    i = tile("#3C4560", "#171B29")
    i.shadow(lambda f: rect(17, 25, 66, 48, 7, f), opacity=.4)
    i.rect(17, 25, 66, 48, 7, i.gradient("#FF9E7A", "#B457C8", "#4B57C9", angle=60))
    play = "M43 38.5 A2.6 2.6 0 0 1 47 36.3 L63 46.6 A2.8 2.8 0 0 1 63 51.4 L47 61.7 A2.6 2.6 0 0 1 43 59.5 Z"
    i.shadow(lambda f: path(play, f), blur=1.5, dy=1.4, opacity=.35).path(play, "#FFFFFF")
    return finish(i)

def scene(i, x, y, w, h, r):
    """The evening hills that are our sign: a picture in a picture."""
    i.cut(rect(x, y, w, h, r), rect(x, y, w, h, 0, i.gradient("#5F74C8", "#F2A98F")),
          circle(x + w * .7, y + h * .38, h * .11, "#FFE9C9"),
          path(f"M{x} {y + h * .68} Q{x + w * .28} {y + h * .42} {x + w * .55} {y + h * .64} T{x + w} {y + h * .52} V{y + h} H{x} Z", "#6E5FA6"),
          path(f"M{x} {y + h * .84} Q{x + w * .35} {y + h * .62} {x + w * .64} {y + h * .82} T{x + w} {y + h * .76} V{y + h} H{x} Z", "#33305F"))

def pictures():
    i = tile("#FFFFFF", "#E6EAF2")
    i.add('<g transform="rotate(-9 50 50)">'); i.shadow(lambda f: rect(21, 25, 54, 44, 4, f), opacity=.25); i.rect(21, 25, 54, 44, 4, "#FFFFFF").rect(24, 28, 48, 34, 2, i.gradient("#A7E0C8", "#5BB7A7")); i.add("</g>")
    i.add('<g transform="rotate(5 50 50)">'); i.shadow(lambda f: rect(25, 29, 54, 46, 4, f), opacity=.35); i.rect(25, 29, 54, 46, 4, "#FFFFFF"); scene(i, 28, 32, 48, 35, 2); i.add("</g>")
    return finish(i)

def photos():
    """Four photos of one album."""
    i = tile("#FFFFFF", "#E9EDF4")
    s, g, o = 31, 4, 17
    def place(k): return o + k % 2 * (s + g), 16 + k // 2 * (s + g)
    for k in range(4): x, y = place(k); i.shadow(lambda f: rect(x, y, s, s, 6.5, f), blur=1.5, dy=1.1, opacity=.28)
    x, y = place(0); scene(i, x, y, s, s, 6.5)
    # The sea, with the sun in it.
    x, y = place(1)
    i.cut(rect(x, y, s, s, 6.5), rect(x, y, s, s, 0, i.gradient("#FFD27A", "#FF8F6B")), circle(x + 15.5, y + 17, 7.4, "#FFF3D4"), rect(x, y + 17, s, 14, 0, i.gradient("#3E8FD0", "#2A5FA8")),
          rect(x + 8.5, y + 19.6, 14, 1.5, .75, "#FFE9B8", fill_opacity=.8), rect(x + 11, y + 23, 9, 1.5, .75, "#FFE9B8", fill_opacity=.6), rect(x + 13, y + 26.4, 5, 1.5, .75, "#FFE9B8", fill_opacity=.4))
    # A flower.
    x, y = place(2)
    i.cut(rect(x, y, s, s, 6.5), rect(x, y, s, s, 0, i.gradient("#9FE0B4", "#3FA678")),
          f'<g transform="translate({x + 15.5} {y + 15.5})">' + "".join(f'<ellipse cx="0" cy="-7" rx="4" ry="6.2" fill="#FFFFFF" fill-opacity=".95" transform="rotate({a})"/>' for a in range(0, 360, 60)) + circle(0, 0, 3.6, "#FFC94D") + "</g>")
    # Mountains at night.
    x, y = place(3)
    i.cut(rect(x, y, s, s, 6.5), rect(x, y, s, s, 0, i.gradient("#1F2A5C", "#7A5BC0")), circle(x + 22, y + 8.5, 3.6, "#FFF6DC"), circle(x + 7, y + 6, .8, "#FFFFFF"), circle(x + 13, y + 10, .7, "#FFFFFF"), circle(x + 27, y + 15, .7, "#FFFFFF"),
          path(f"M{x} {y + 25} L{x + 10} {y + 12} L{x + 17} {y + 21} L{x + 22.5} {y + 15} L{x + 31} {y + 25} V{y + 31} H{x} Z", "#2B2A5E"), path(f"M{x + 10} {y + 12} L{x + 13.6} {y + 16.600} L{x + 10.6} {y + 16} L{x + 7} {y + 15.900} Z", "#FFFFFF"))
    return finish(i)

def books():
    """An open book with a ribbon."""
    i = tile("#FFB25A", "#EE6B2F")
    left = "M50 33 C42 26.5 31 24.5 18.5 25.5 V67.5 C31 66.5 42 68.5 50 75 Z"
    right = "M50 33 C58 26.5 69 24.5 81.5 25.5 V67.5 C69 66.5 58 68.5 50 75 Z"
    i.shadow(lambda f: path(left, f) + path(right, f), blur=2.2, dy=2, opacity=.35)
    i.path(left, i.gradient("#FFFFFF", "#E9E2D8", angle=0)).path(right, i.gradient("#E4DCD0", "#FFFFFF", angle=0))
    for k in range(4):
        y = 35.5 + k * 7
        i.path(f"M25 {y} C32 {y - .3} 38 {y + 1.2} 43.5 {y + 4}", "none", stroke="#C9BFB0", stroke_width=2, stroke_linecap="round")
        if k < 3: i.path(f"M75 {y} C68 {y - .3} 62 {y + 1.2} 56.5 {y + 4}", "none", stroke="#C9BFB0", stroke_width=2, stroke_linecap="round")
    i.path("M67 25.6 V45 L71 41.4 L75 45 V25.2 Z", "#D8394C")
    return finish(i)

def mail():
    """A letter in its envelope, with a seal."""
    i = tile("#5BB8F7", "#2A63D8")
    box = lambda f: rect(17, 29.5, 66, 46, 6.5, f)
    i.shadow(box, blur=2.4, dy=2.2, opacity=.35)
    i.cut(box("#000000"), rect(17, 29.5, 66, 46, 0, i.gradient("#FFFFFF", "#DDE7F4")),
          path("M17 77 L42 52.500 H58 L83 77 Z", "#CFDCEE"),
          path("M14 27 H86 L55.500 55.500 A8 8 0 0 1 44.500 55.500 Z", "#9DB4D6", fill_opacity=.55),
          path("M14 25 H86 L55.500 53.500 A8 8 0 0 1 44.500 53.500 Z", i.gradient("#FFFFFF", "#EEF3FA")))
    i.circle(50, 54.5, 7.2, i.gradient("#F0607A", "#C4304E"))
    i.path("M50 50.600 L51.100 53.300 L53.900 53.500 L51.800 55.300 L52.500 58.100 L50 56.600 L47.500 58.100 L48.200 55.300 L46.100 53.500 L48.900 53.300 Z", "#FFFFFF", fill_opacity=.9)
    return finish(i)

def camera():
    i = tile("#8EDDF0", "#2C8FC4")
    body = "M21 41 A6 6 0 0 1 27 35 H35 L39 28.6 A4 4 0 0 1 42.4 27 H57.6 A4 4 0 0 1 61 28.6 L65 35 H73 A6 6 0 0 1 79 41 V64 A6 6 0 0 1 73 70 H27 A6 6 0 0 1 21 64 Z"
    i.shadow(lambda f: path(body, f), opacity=.3).path(body, i.gradient("#FFFFFF", "#DCE8F0"))
    i.circle(50, 51, 14.5, "#27384A").circle(50, 51, 11, i.gradient("#7386E8", "#2B2F6B")).circle(46, 46.6, 3.2, "#FFFFFF", fill_opacity=.75)
    i.circle(71, 42.5, 2.2, "#F2836B")
    return finish(i)

def snapshots():
    """A clock whose hand goes back."""
    i = tile("#7FD6C6", "#1F7F8C")
    i.shadow(lambda f: rect(23, 23, 54, 54, 27, f), opacity=.32)
    i.circle(50, 50, 27, i.gradient("#FFFFFF", "#E2F0F2"))
    for x, y, w, h in ((49, 28, 2, 5), (49, 67, 2, 5), (28, 49, 5, 2), (67, 49, 5, 2)): i.rect(x, y, w, h, 1, "#9DB9C0")
    i.line("M50 35.5 V50 L60 56", "#22454F", 3.6)
    i.circle(50, 50, 3, "#22454F")
    i.line("M24.5 31 A32.5 32.5 0 0 0 19 58", "#FFFFFF", 4.2)
    i.path("M16.5 33.5 L31 35.500 L27.5 21.500 Z", "#FFFFFF")
    return finish(i)

def monitor():
    i = tile("#4E6C8C", "#1E2E48")
    # What each part of the computer is doing, as levels.
    for k, level in enumerate((3, 5, 2, 4)):
        for row in range(6):
            x, y, on = 21 + k * 15.3, 69 - row * 9.6, row < level
            color = ("#7BE8C3", "#7BE8C3", "#A6E59A", "#FFD873", "#FF9F7A", "#FF7F86")[row]
            i.rect(x, y, 12, 6.8, 2.6, color if on else "#FFFFFF", fill_opacity=1 if on else .13)
    return finish(i)

def installer():
    i = tile("#8E7BF0", "#4B35B8")
    # The flower comes down to a drive.
    i.shadow(lambda f: rect(22, 58, 56, 20, 6, f), blur=1.8, opacity=.32).rect(22, 58, 56, 20, 6, i.gradient("#FFFFFF", "#D8D6F2"))
    i.circle(69, 68, 2.6, "#6BD8A4").rect(30, 66.6, 22, 2.8, 1.4, "#A9A2DA")
    i.add(at(50, 31, 1.45, petals(5, "M0 -2.4C-3.6 -4.6 -3.9 -9 0 -11.2C3.9 -9 3.6 -4.6 0 -2.4Z", "#FFFFFF")))
    i.line("M50 45 V52 M45.4 49 L50 53.6 L54.6 49", "#FFFFFF", 2.8)
    return finish(i)

def store():
    i = tile("#7FE0B5", "#1F9E86")
    bag = "M27 39 H73 L77 69 A6 6 0 0 1 71 76 H29 A6 6 0 0 1 23 69 Z"
    i.line("M39 45 V34 A11 11 0 0 1 61 34 V45", "#0F6E5E", 4.4)
    i.shadow(lambda f: path(bag, f), opacity=.28).path(bag, i.gradient("#FFFFFF", "#DDF3EA"))
    i.line("M39 45 V39 M61 45 V39", "#FFFFFF", 4.4)
    i.line("M50 48 V64 M42.5 57.5 L50 65 L57.5 57.5", "#1F9E86", 4.6)
    return finish(i)

def help_():
    i = tile("#9AA8FF", "#5A5FE0")
    i.shadow(lambda f: circle(50, 49, 28, f), opacity=.25).circle(50, 49, 28, i.gradient("#FFFFFF", "#E1E5FF"))
    i.line("M41.5 42 A8.7 8.7 0 1 1 54 49.6 C51 51.4 50 53 50 56.4", "#5A5FE0", 5.2).circle(50, 64.6, 3.2, "#5A5FE0")
    return finish(i)

def program():
    """For programs about which nothing is known."""
    i = tile("#C3CBDA", "#8792A8")
    for x, y, c in ((24, 23, .95), (53, 23, .55), (24, 52, .55), (53, 52, .8)): i.rect(x, y, 23, 23, 6, "#FFFFFF", fill_opacity=c)
    return finish(i)

def chat():
    i = tile("#7FE3DE", "#1E93AE")
    far = "M33 25 H61 A11 11 0 0 1 72 36 V44 A11 11 0 0 1 61 55 H40 L29 63.500 V54.500 A11 11 0 0 1 22 44 V36 A11 11 0 0 1 33 25 Z"
    near = "M49 40 H69 A10.500 10.500 0 0 1 79.500 50.500 V57 A10.500 10.500 0 0 1 72 67.200 V76 L61.500 67.500 H49 A10.500 10.500 0 0 1 38.500 57 V50.500 A10.500 10.500 0 0 1 49 40 Z"
    i.shadow(lambda f: path(far, f), opacity=.2).path(far, "#FFFFFF", fill_opacity=.5)
    i.shadow(lambda f: path(near, f), opacity=.28).path(near, i.gradient("#FFFFFF", "#DDF5F6"))
    i.rect(47, 48.5, 24, 3.2, 1.6, "#2A9DB5").rect(47, 55.5, 15, 3.2, 1.6, "#2A9DB5", fill_opacity=.55)
    return finish(i)

def notes():
    i = tile("#FFFFFF", "#EBEDF4")
    i.cut(rect(*BODY), path("M8 37 H92 M8 51 H92 M8 65 H92 M8 79 H92", stroke="#B9C4DC", stroke_width=1.1, stroke_opacity=.8), rect(24, 7, 1.4, 84, 0, "#F2919B"))
    i.line("M33 35 C36 25 41 25 39 33 C38 38 44 36 47 31 S53 28 52 34 S59 36 63 31", "#5B4BCB", 2.8)
    i.line("M33 49.500 C37 42 41 44 41 48 S48 50 51 46 S58 44 59 48.500 S66 49 69 45.500", "#5B4BCB", 2.8)
    ribbon = "M70 7 H82 V33 L76 28 L70 33 Z"
    i.shadow(lambda f: path(ribbon, f), blur=1.2, dy=1, opacity=.3).path(ribbon, i.gradient("#FF9A86", "#E9577A"))
    return finish(i)

def clock():
    i = tile("#56509B", "#F19C86")
    # A day: the hour hand ends in the sun.
    i.circle(50, 49, 30, stroke="#FFFFFF", stroke_opacity=.28, stroke_width=5)
    i.line("M50 19 A30 30 0 0 1 77.700 60.500", "#FFFFFF", 5)
    i.line("M50 49 V30", "#FFFFFF", 4.6)
    i.line("M50 49 L63.500 54.600", "#FFFFFF", 4.6)
    i.shadow(lambda f: circle(77.7, 60.5, 7.4, f), blur=1.4, dy=1.2, opacity=.35).circle(77.7, 60.5, 7.4, i.gradient("#FFF0C4", "#FFCB6B")).circle(50, 49, 3.6, "#FFFFFF")
    return finish(i)

def weather():
    i = tile("#4FA6F2", "#2B62D0")
    cloud = "M33 74 A13.500 13.500 0 0 1 31 47.200 A19.500 19.500 0 0 1 68.200 42.600 A16 16 0 0 1 68 74 Z"
    i.shadow(lambda f: circle(64, 35, 15.5, f), blur=5, dy=0, opacity=.22).circle(64, 35, 15.5, i.gradient("#FFE9A0", "#FFC247"))
    i.shadow(lambda f: path(cloud, f), opacity=.28).path(cloud, i.gradient("#FFFFFF", "#DCEBFF"))
    return finish(i)

def dictionary():
    i = tile("#C7685C", "#8E3346")
    i.shadow(lambda f: rect(25, 20, 51, 61, 6, f), opacity=.3).rect(25, 20, 51, 61, 6, "#F3E9DC").rect(29, 73, 47, 3, 1, "#CDBBA8").rect(29, 77, 47, 1.6, .8, "#CDBBA8")
    i.rect(25, 18, 51, 54, 6, i.gradient("#FFFFFF", "#F4ECE2"))
    i.line("M38.500 58 L49.500 30 H51.500 L62.500 58 M42.500 49 H58.500", "#9B3B4A", 5)
    return finish(i)

def fonts():
    i = tile("#FFFFFF", "#E6EAF2")
    i.shadow(lambda f: path("M33 76 V72 L39 70.500 V27.500 L33 26 V22 H70 V37 H65.500 L63.500 28 H48 V46 H58 L59.500 40 H63 V58 H59.500 L58 52 H48 V70.500 L55 72 V76 Z", f), blur=2, dy=1.6, opacity=.22)
    i.path("M33 76 V72 L39 70.500 V27.500 L33 26 V22 H70 V37 H65.500 L63.500 28 H48 V46 H58 L59.500 40 H63 V58 H59.500 L58 52 H48 V70.500 L55 72 V76 Z", i.gradient("#6C86F5", "#3D4FC4"))
    return finish(i)

def information():
    i = tile("#8FA3BC", "#5A6C87")
    # A chip, and what there is to know about it.
    for at in (33, 44.3, 55.7, 67):
        i.line(f"M{at} 17 V82", "#E9EFF7", 3.4).line(f"M17 {at - .5} H83", "#E9EFF7", 3.4)
    i.shadow(lambda f: rect(25, 24.5, 50, 50, 8, f), opacity=.35).rect(25, 24.5, 50, 50, 8, i.gradient("#3A4660", "#1F273A"))
    i.circle(50, 38, 3.9, "#FFFFFF").line("M45 47.500 H51 V62 M44 62 H57.500", "#FFFFFF", 4.4)
    return finish(i)

def disks():
    i = tile("#DDE3EC", "#AEB9C9")
    # A disk drive, and the stethoscope's end on it.
    i.shadow(lambda f: path("M25 22 H75 L85 58 V73 A6 6 0 0 1 79 79 H21 A6 6 0 0 1 15 73 V58 Z", f), opacity=.3)
    i.path("M25 22 H75 L85 58 H15 Z", i.gradient("#FBFCFE", "#D3DBE6")).path("M15 58 H85 V73 A6 6 0 0 1 79 79 H21 A6 6 0 0 1 15 73 Z", i.gradient("#8793A7", "#59657B"))
    i.circle(74, 68.5, 3.2, "#7BE3A0").line("M24 68.500 H46", "#FFFFFF", 3.6)
    i.circle(50, 40, 13.5, i.gradient("#5AA0FF", "#2E62D9")).line("M50 33 V47 M43 40 H57", "#FFFFFF", 4.2)
    return finish(i)

def logs():
    i = tile("#39435A", "#1B2132")
    for y, color, width in ((27, "#7BE3A0", 34), (40, "#FFFFFF", 46), (53, "#FFC247", 28), (66, "#FF7A6B", 40)):
        i.circle(23, y, 3.6, color).line(f"M33 {y - .01} H{33 + width}", "#E9EFF7", 4.4)
    return finish(i)

def queue():
    i = tile("#6FC3F7", "#3577DE")
    i.shadow(lambda f: rect(31, 18, 38, 34, 3, f), opacity=.2).rect(31, 18, 38, 34, 3, "#FFFFFF")
    i.line("M38 27.500 H62 M38 35.500 H55", "#B9C7DA", 3.4)
    i.shadow(lambda f: rect(17, 43, 66, 30, 8, f), opacity=.35).rect(17, 43, 66, 30, 8, i.gradient("#FFFFFF", "#D6DEE9"))
    i.circle(73, 53, 2.8, "#35B37E").shadow(lambda f: rect(30, 60, 40, 22, 3, f), blur=1.5, opacity=.3).rect(30, 60, 40, 22, 3, "#FFFFFF").line("M37 68 H63 M37 75 H54", "#8FA3BC", 3.2)
    return finish(i)

def maps():
    i = tile("#CDEFD2", "#9EDBB8")
    i.cut(rect(*BODY), path("M8 60 C28 50 34 78 58 66 S84 50 92 56 V91 H8 Z", "#84C9EA"), path("M-2 30 C30 40 44 20 100 36", stroke="#FFFFFF", stroke_width=8),
          path("M34 0 C30 34 52 52 46 100", stroke="#FFFFFF", stroke_width=8), path("M34 0 C30 34 52 52 46 100", stroke="#FFC964", stroke_width=3.6))
    pin = "M62 20 C52.500 20 46 27 46 35.500 C46 47 62 63 62 63 C62 63 78 47 78 35.500 C78 27 71.500 20 62 20 Z"
    i.shadow(lambda f: path(pin, f), blur=2, dy=2, opacity=.4).path(pin, i.gradient("#FF8C7C", "#E44F66")).circle(62, 35.5, 6.2, "#FFFFFF")
    return finish(i)

def contacts():
    i = tile("#F6C9A0", "#D98E63")
    i.cut(rect(*BODY), rect(8, 7, 13, 84, 0, "#A8623F", fill_opacity=.55))
    i.shadow(lambda f: circle(55, 49, 24, f), opacity=.25).circle(55, 49, 24, i.gradient("#FFFFFF", "#FBEADD"))
    i.cut(circle(55, 49, 24), circle(55, 42.5, 8.6, "#C9835A"), '<ellipse cx="55" cy="69" rx="16.500" ry="14" fill="#C9835A"/>')
    return finish(i)

# --- Folders

BLUE = ("#4B93DC", "#2E74C2", "#A5D8FA", "#58A6EA", "#2F76C4")
def folder(glyph=None, colors=BLUE, is_open=False):
    """Back, paper, front. `glyph` is drawn on the front, as if pressed into it."""
    back_top, back_bottom, top, bottom, ink = colors
    i = Icon()
    i.shadow(lambda f: rect(10, 30, 80, 53, 7, f), blur=2.6, dy=2, opacity=.36)
    i.path("M8 27 A7 7 0 0 1 15 20 H35 C38.500 20 40.300 21.200 42.500 23.800 L45.300 27 H85 A7 7 0 0 1 92 34 V76 A7 7 0 0 1 85 83 H15 A7 7 0 0 1 8 76 Z", i.gradient(back_top, back_bottom))
    if is_open:
        i.rect(15, 31, 70, 40, 3, i.gradient("#FFFFFF", "#E6EBF2"))
        front = "M9.500 47 A5.500 5.500 0 0 1 15 42 H85 A5.500 5.500 0 0 1 90.500 48 L87.500 77 A6.500 6.500 0 0 1 81 83 H19 A6.500 6.500 0 0 1 12.500 77 Z"
        i.shadow(lambda f: path(front, f), blur=1.6, dy=-.6, opacity=.28)
    else:
        i.rect(13, 30.5, 74, 10, 2.5, "#FFFFFF", fill_opacity=.85)
        front = "M8 40.500 A6.500 6.500 0 0 1 14.500 34 H85.500 A6.500 6.500 0 0 1 92 40.500 V76 A7 7 0 0 1 85 83 H15 A7 7 0 0 1 8 76 Z"
        i.shadow(lambda f: path(front, f), blur=1.2, dy=-.5, opacity=.25)
    i.path(front, i.gradient(top, bottom))
    i.add(f'<g clip-path="{i.clip(path(front))}">' + path(front, stroke=i.gradient(("#fff", .75), ("#fff", .05)), stroke_width=1.6) + "</g>")
    if glyph:
        y = 61.5 if is_open else 58.5
        i.add(f'<g transform="translate(50 {y + .9})" opacity=".45">{glyph("#fff")}</g><g transform="translate(50 {y})" opacity=".62">{glyph(ink)}</g>')
    return i

def ink(d, width=3.6):
    """A drawing in lines, around 0,0 and about 28 wide."""
    return lambda c: path(d, "none", stroke=c, stroke_width=width, stroke_linecap="round", stroke_linejoin="round")
def solid(d): return lambda c: path(d, c)

GLYPHS = {
    "documents": ink("M-9 -13 H4 L10 -7 V13 H-9 Z M-4 -2 H5 M-4 5 H5", 3),
    "download": ink("M0 -13 V7 M-8 -1 L0 7 L8 -1 M-11 13 H11"),
    "music": lambda c: path("M-5 8 V-10 L9 -13 V5", "none", stroke=c, stroke_width=3.4, stroke_linejoin="round") + '<ellipse cx="-8.600" cy="8.500" rx="5" ry="4" fill="{0}"/><ellipse cx="5.400" cy="5.500" rx="5" ry="4" fill="{0}"/>'.format(c),
    "pictures": lambda c: rect(-13.5, -11, 27, 22, 3, stroke=c, stroke_width=3) + path("M-11 8 L-4 -1 L2 5 L6 1.500 L11 7", "none", stroke=c, stroke_width=3, stroke_linejoin="round") + circle(5.5, -4.5, 2.4, c),
    "videos": lambda c: rect(-14, -9, 19, 18, 3.5, c) + path("M7 -2.500 L14 -7.500 V7.500 L7 2.500 Z", c, stroke=c, stroke_width=1.5, stroke_linejoin="round"),
    "publicshare": lambda c: circle(0, -7, 4.6, c) + path("M-9 11 C-9 3 -5 0 0 0 S9 3 9 11 Z", c) + circle(-12, -2, 3, c) + circle(12, -2, 3, c),
    "templates": lambda c: path("M-9 -12 H9 V12 H-9 Z", "none", stroke=c, stroke_width=3, stroke_dasharray="4.500 4.500", stroke_linecap="round", stroke_linejoin="round"),
    "home": solid("M0 -13.500 L14 -1.500 H10 V12 H3.500 V3.500 H-3.500 V12 H-10 V-1.500 H-14 Z"),
    "desktop": lambda c: rect(-14, -11, 28, 18, 3, stroke=c, stroke_width=3) + path("M-6 13 H6 M0 7 V13", "none", stroke=c, stroke_width=3, stroke_linecap="round"),
    "remote": lambda c: circle(0, 0, 12.5, stroke=c, stroke_width=3) + path("M-12.500 0 H12.500 M0 -12.500 C-7.500 -6 -7.500 6 0 12.500 C7.500 6 7.500 -6 0 -12.500", "none", stroke=c, stroke_width=2.6),
    "games": lambda c: path("M-8 -7 H8 A7 7 0 0 1 15 0 L13.500 7 A4 4 0 0 1 6.500 8.500 L4 5 H-4 L-6.500 8.500 A4 4 0 0 1 -13.500 7 L-15 0 A7 7 0 0 1 -8 -7 Z", c),
    # An A of a pencil, a brush and a ruler; a wrench.
    "apps": ink("M1.500 -12.500 L-8.500 7.500 M-1.500 -12.500 L8.500 7.500 M-14 3.500 H14 M-10 10.500 L-11.200 13 M10 10.500 L11.200 13", 3.4),
    "tools": lambda c: path("M13.200 -8.600 L8.600 -4 L4.600 -4.600 L4 -8.600 L8.600 -13.200 A8 8 0 0 0 -1.600 -3 L-12.400 7.800 A3.300 3.300 0 0 0 -7.800 12.400 L3 1.600 A8 8 0 0 0 13.200 -8.600 Z", c, stroke=c, stroke_width=1.2, stroke_linejoin="round"),
}

# --- Papers

PAGE = "M22 14 A6 6 0 0 1 28 8 H57 L78 29 V86 A6 6 0 0 1 72 92 H28 A6 6 0 0 1 22 86 Z"
def paper(draw=None, ending=None, color="#8A92A3"):
    i = Icon()
    i.shadow(lambda f: path(PAGE, f), blur=2.4, dy=1.8, opacity=.36)
    i.path(PAGE, i.gradient("#FFFFFF", "#EFF1F5"))
    if draw: i.add(f'<g clip-path="{i.clip(path(PAGE))}">'); draw(i); i.add("</g>")
    if ending: i.text(ending, 50, 84.5, 11.5, color)
    i.path(PAGE, stroke="#1B2233", stroke_opacity=.16, stroke_width=.7)
    fold = "M57 8 L78 29 H63 A6 6 0 0 1 57 23 Z"
    i.shadow(lambda f: path("M57 12 L75 29.500 H63 A6 6 0 0 1 57 23 Z", f), blur=1.3, dy=1.4, opacity=.28)
    i.path(fold, i.gradient("#FFFFFF", "#D9DDE5"))
    return i

def lines(color="#B9C0CE", rows=6, top=38, left=31, width=38, step=7, short=.55):
    def draw(i):
        for k in range(rows): i.rect(left, top + k * step, width * (short if k == rows - 1 else 1), 2.8, 1.4, color)
    return draw
def mark(shapes, top=52):
    """Something in colour in the middle of the page."""
    return lambda i: i.add(f'<g transform="translate(50 {top})">{shapes(i)}</g>')

def document(i): i.rect(31, 22, 19, 3.6, 1.8, "#5B8DEF"); lines()(i)
def sheet(i):
    i.rect(30, 36, 40, 38, 3, "#FFFFFF", stroke="#5DBB8A", stroke_width=2)
    i.cut(rect(30, 36, 40, 38, 3), rect(30, 36, 40, 8.5, 0, "#5DBB8A"))
    i.path("M30 54 H70 M30 64 H70 M43.500 44 V74 M57 44 V74", stroke="#5DBB8A", stroke_width=1.5, stroke_opacity=.6)
def slides(i):
    i.rect(29, 38, 42, 29, 3.5, i.gradient("#FFB27A", "#F0744F"))
    for x, h in ((37, 9), (46, 15), (55, 20)): i.rect(x, 62 - h, 6, h, 1.4, "#FFFFFF", fill_opacity=.95)
    i.line("M50 67 V74 M43 76 L50 70 L57 76", "#C9CFDA", 2.4)
def portable(i):
    i.rect(22, 60, 56, 17, 0, i.gradient("#F2727A", "#DB4254")); i.text("PDF", 50, 72.8, 12, "#FFFFFF", 800); lines(rows=2, top=40, short=.7)(i)
def picture(i): scene(i, 29, 36, 42, 36, 3)
def archive(i):
    for k in range(9): i.rect(50 if k % 2 else 44, 8 + k * 5, 6, 5, 0, "#7C879B")
    i.rect(43, 52, 14, 18, 4, i.gradient("#AEB8CA", "#7F8A9F")).rect(47, 60, 6, 6.5, 1.8, "#FFFFFF")
NOTE = lambda c: path("M-7 11 V-14 L14 -19 V6", "none", stroke=c, stroke_width=4.2, stroke_linejoin="round") + '<ellipse cx="-12" cy="11.500" rx="7" ry="5.500" fill="{0}"/><ellipse cx="9" cy="6.500" rx="7" ry="5.500" fill="{0}"/>'.format(c)
def film(i):
    i.rect(29, 37, 42, 32, 4, i.gradient("#5B657D", "#333B4E"))
    for x in range(5):
        for y in (39.5, 63): i.rect(32 + x * 8, y, 4.2, 3.6, 1, "#FFFFFF", fill_opacity=.85)
    i.path("M45.500 47.500 L57 53 L45.500 58.500 Z", "#FFFFFF", stroke="#FFFFFF", stroke_width=1.5, stroke_linejoin="round")
def code(i): i.line("M41 43 L31 54 L41 65 M59 43 L69 54 L59 65", "#7A6BE6", 4.4).line("M53.500 40 L46.500 68", "#B4AAF5", 4)
def script(i):
    i.rect(29, 38, 42, 34, 4.5, i.gradient("#3A4154", "#20242F")); i.line("M36 47 L42.500 52.500 L36 58", "#8BE3B4", 3.2).rect(45, 57, 11, 3.2, 1.6, "#FFFFFF")
def web(i):
    i.circle(50, 54, 18, i.gradient("#6FE0D2", "#2F86DA"))
    i.cut(circle(50, 54, 18), '<ellipse cx="50" cy="54" rx="8" ry="18" fill="none" stroke="#fff" stroke-width="1.800"/>' + path("M32 54 H68 M34 45 H66 M34 63 H66", stroke="#fff", stroke_width=1.8))
def font(i): i.text("Aa", 50, 66, 31, i.gradient("#4C5568", "#2B3140"), 600)
def executable(i):
    for x, y, c in ((35, 40, "#8C7BF2"), (51.5, 40, "#B4AAF5"), (35, 56.5, "#B4AAF5"), (51.5, 56.5, "#8C7BF2")): i.rect(x, y, 13.5, 13.5, 3.6, c)
def package(i):
    i.path("M50 36 L69 45 V65 L50 74 L31 65 V45 Z", "#DDA968").path("M50 54 L69 45 V65 L50 74 Z", "#C18B4B").path("M50 36 L69 45 L50 54 L31 45 Z", "#F0C88E").path("M40.500 40.500 L59.500 49.500 V56 L55.500 54.200 V51.300 L36.500 42.400 Z", "#FFF4DF")
def disk(i): i.circle(50, 55, 18, i.gradient("#D9DEE8", "#A9B2C2")).circle(50, 55, 18, stroke="#fff", stroke_opacity=.7, stroke_width=1).circle(50, 55, 6, "#FFFFFF").circle(50, 55, 2.6, "#B5BDCB")
def contact(i): i.circle(50, 47, 8.5, "#D98E63"); i.path("M33 71 C33 60 41 57.500 50 57.500 S67 60 67 71 Z", "#D98E63")
def event(i): i.rect(31, 38, 38, 35, 4, "#F4F5F9", stroke="#C4CAD6", stroke_width=1).path("M31 48 V42 A4 4 0 0 1 35 38 H65 A4 4 0 0 1 69 42 V48 Z", "#7B69E6"); i.circle(50, 60, 5.5, "#F0655F")
def message(i): i.rect(30, 42, 40, 28, 3.5, "#FFE3E0", stroke="#E7667D", stroke_width=2).line("M31.500 45 L50 59 L68.500 45", "#E7667D", 2.2)
def book(i): i.rect(33, 37, 34, 37, 3, i.gradient("#8C7BF2", "#5B47CC")).rect(33, 37, 5, 37, 0, "#000", fill_opacity=.16).rect(43, 45, 18, 3, 1.5, "#FFFFFF").rect(43, 51, 12, 3, 1.5, "#FFFFFF", fill_opacity=.7)
def drawing(i): i.line("M34 68 C36 40 60 74 66 41", "#EE6C8B", 3).rect(30.5, 64.5, 7, 7, 1.6, "#FFFFFF", stroke="#5B8DEF", stroke_width=2).rect(62.5, 37.5, 7, 7, 1.6, "#FFFFFF", stroke="#5B8DEF", stroke_width=2)
def unknown(i): i.line("M44 47 A6.500 6.500 0 1 1 53 52.800 C50.800 54.200 50 55.500 50 58", "#AEB6C5", 3.8).circle(50, 64.5, 2.5, "#AEB6C5")

# --- Trash

def trash(full):
    i = Icon()
    can = "M21 27 H79 L74.200 85.400 A7.500 7.500 0 0 1 66.700 92 H33.300 A7.500 7.500 0 0 1 25.800 85.400 Z"
    i.add(f'<ellipse cx="50" cy="91" rx="25" ry="3.500" fill="#000" opacity=".36" filter="{i.blur(2)}"/>')
    i.path(can, i.gradient(("#FBFCFE", .94), ("#C6CEDA", .95)))
    # A woven basket, seen against the light.
    weave = "".join(path(f"M{x} 27 L{50 + (x - 50) * .82:.1f} 92", stroke="#7D889C", stroke_width=1.5, stroke_opacity=.5) for x in range(26, 80, 6))
    weave += "".join(path(f"M18 {y} Q50 {y + 5} 82 {y}", stroke="#7D889C", stroke_width=1.3, stroke_opacity=.34) for y in range(36, 92, 7))
    i.cut(path(can), weave, rect(21, 27, 12, 65, 0, i.gradient(("#fff", .7), ("#fff", 0), angle=0)), rect(62, 27, 18, 65, 0, i.gradient(("#3A4560", 0), ("#3A4560", .24), angle=0)))
    i.add('<ellipse cx="50" cy="26" rx="32" ry="7" fill="{}"/>'.format(i.gradient("#FFFFFF", "#CBD2DE")), '<ellipse cx="50" cy="26.300" rx="27.800" ry="4.900" fill="{}"/>'.format(i.gradient("#5D6880", "#8E99AE")))
    if full:
        balls = (("M28 27 L31 14 L38 10 L46 13 L51 22 L48 30 H31 Z", "#FFFFFF", "#D7DDE7"), ("M50 29 L48 16 L56 8 L66 10 L72 19 L70 28 Z", "#FDFDFE", "#CBD3DF"), ("M39 30 L41 18 L49 15 L58 20 L59 30 Z", "#FFFFFF", "#E1E6EE"))
        for d, a, b in balls: i.shadow(lambda f: path(d, f), blur=1, dy=1, opacity=.2).path(d, i.gradient(a, b), stroke="#75819A", stroke_opacity=.3, stroke_width=.6, stroke_linejoin="round")
        i.path("M33 20 L39 17 L43 22 M55 13 L60 17 L67 15 M45 22 L50 20 L54 25", stroke="#75819A", stroke_opacity=.4, stroke_width=.9, stroke_linecap="round", stroke_linejoin="round")
        # The front of the rim stays in front of the paper.
        i.path("M18 26 A32 7 0 0 0 82 26 L77.800 26.300 A27.800 4.900 0 0 1 22.200 26.300 Z", i.gradient("#FFFFFF", "#C9D0DC"))
    i.add('<ellipse cx="50" cy="26" rx="31.700" ry="6.700" fill="none" stroke="#2A3450" stroke-opacity=".160" stroke-width=".700"/>')
    return i

# --- Devices

def drive(*, colors=("#F1F4F8", "#B4BDCB"), label=None, light="#7BE0A8"):
    i = Icon()
    i.shadow(lambda f: rect(13, 30, 74, 48, 9, f), opacity=.4)
    i.path("M22 24 H78 A5 5 0 0 1 82.500 27 L87 57 H13 L17.500 27 A5 5 0 0 1 22 24 Z", i.gradient("#FFFFFF", colors[0]))
    i.rect(13, 54, 74, 23, 7, i.gradient(colors[0], colors[1])).rect(13.4, 54.4, 73.2, 22.2, 6.6, stroke="#1B2233", stroke_opacity=.16, stroke_width=.8)
    i.circle(77, 65.5, 2.6, light).rect(22, 64, 26, 3, 1.5, "#7E899C", fill_opacity=.6)
    if label: i.add(f'<g transform="translate(50 40)" opacity=".7">{label("#8D98AB")}</g>')
    return i
def stick():
    i = Icon()
    i.add('<g transform="rotate(38 50 50)">'); i.shadow(lambda f: rect(36, 30, 28, 58, 7, f), opacity=.4)
    i.rect(41, 10, 18, 24, 2, i.gradient("#F4F6F9", "#B9C1CE")).rect(45, 16, 4, 5, .8, "#6D788C").rect(51, 16, 4, 5, .8, "#6D788C")
    i.rect(36, 30, 28, 58, 7, i.gradient("#9387F2", "#5C4BCB")).rect(36.5, 30.5, 27, 57, 6.5, stroke="#fff", stroke_opacity=.35, stroke_width=1).circle(50, 79, 2.8, "#fff", fill_opacity=.7); i.add("</g>")
    return i
def disc():
    i = Icon()
    i.shadow(lambda f: circle(50, 50, 40, f), opacity=.38).circle(50, 50, 40, i.gradient("#F2F5FA", "#B9C3D4", "#EDF1F7", angle=40))
    for a, c in ((20, "#FFB8C8"), (65, "#FFE3A8"), (200, "#A9E8D6"), (245, "#B7B6FF")):
        i.add(f'<path d="M50 50 L90 50 A40 40 0 0 1 {50 + 40 * math.cos(math.radians(24)):.2f} {50 + 40 * math.sin(math.radians(24)):.2f} Z" transform="rotate({a} 50 50)" fill="{c}" opacity=".6"/>')
    return i.circle(50, 50, 40, stroke="#1B2233", stroke_opacity=.18, stroke_width=.8).circle(50, 50, 14, "#F5F7FA", fill_opacity=.9).circle(50, 50, 6, "#8B96A9", fill_opacity=.5)
def display(i, x, y, w, h):
    i.shadow(lambda f: rect(x, y, w, h, 5, f), opacity=.4).rect(x, y, w, h, 5, i.gradient("#4B5468", "#262C3A")); scene(i, x + 3, y + 3, w - 6, h - 6, 2.5)
def computer():
    i = Icon(); i.path("M42 70 H58 L61 84 H39 Z", i.gradient("#AEB8C8", "#DDE2EA")); i.rect(31, 83, 38, 4, 2, "#C5CCD8"); display(i, 9, 18, 82, 54); return i
def laptop():
    i = Icon(); display(i, 17, 22, 66, 46); i.path("M6 69 H94 L90.500 76.500 A4 4 0 0 1 87 78.500 H13 A4 4 0 0 1 9.500 76.500 Z", i.gradient("#F0F3F7", "#AEB8C7")); return i.path("M41 69 H59 L58 71.500 H42 Z", "#95A0B2")
def phone():
    i = Icon(); display(i, 28, 8, 44, 84); return i.rect(44, 13, 12, 3, 1.5, "#141824")
def printer():
    i = Icon(); i.shadow(lambda f: rect(14, 40, 72, 36, 8, f), opacity=.4)
    i.rect(26, 14, 48, 34, 3, i.gradient("#FFFFFF", "#E6EAF1")).rect(14, 38, 72, 38, 8, i.gradient("#E9EDF3", "#A5B0C2")).rect(24, 58, 52, 5, 2.5, "#3F495C").circle(77, 47, 2.6, "#7BE0A8")
    i.path("M28 61 H72 L75 87 A3 3 0 0 1 72 90 H28 A3 3 0 0 1 25 87 Z", i.gradient("#E3E8F0", "#FFFFFF")); lines(rows=3, top=68, left=34, width=32, step=6)(i); return i
def server():
    i = Icon(); i.shadow(lambda f: rect(15, 14, 70, 72, 8, f), opacity=.4)
    for y in (14, 39, 64): i.rect(15, y, 70, 22, 6, i.gradient("#EDF1F6", "#AEB8C8")).circle(75, y + 11, 2.8, "#7BE0A8").rect(24, y + 9.500, 28, 3, 1.5, "#7E899C", fill_opacity=.6)
    return i
def speaker():
    i = Icon(); i.shadow(lambda f: rect(27, 9, 46, 82, 10, f), opacity=.4).rect(27, 9, 46, 82, 10, i.gradient("#5A6378", "#2B3140"))
    for y, r in ((30, 9), (62, 16)): i.circle(50, y, r, i.gradient("#1E2330", "#4A5369")).circle(50, y, r * .5, i.gradient("#8C95AA", "#4B5468"))
    return i
def headphones():
    i = Icon(); i.line("M20 62 V50 A30 30 0 0 1 80 50 V62", "#4B5468", 7)
    for x in (13, 69): i.shadow(lambda f: rect(x, 54, 18, 32, 8, f), opacity=.35).rect(x, 54, 18, 32, 8, i.gradient("#9387F2", "#5C4BCB"))
    return i

# --- Signs

def sign(shape, colors, draw):
    i = Icon(); i.shadow(lambda f: path(shape, f), blur=2.4, dy=2, opacity=.34).path(shape, i.gradient(*colors))
    i.add(f'<g clip-path="{i.clip(path(shape))}">' + path(shape, stroke=i.gradient(("#fff", .6), ("#fff", .05)), stroke_width=2) + "</g>"); draw(i); return i
ROUND = "M50 10 A40 40 0 1 1 49.990 10 Z"
def warning(): return sign("M43.500 15.500 A7.500 7.500 0 0 1 56.500 15.500 L91 76 A7.500 7.500 0 0 1 84.500 87 H15.500 A7.500 7.500 0 0 1 9 76 Z", ("#FFD566", "#F5A623"),
    lambda i: i.line("M50 37 V58", "#5A3A05", 7.5).circle(50, 72, 4.6, "#5A3A05"))
def error(): return sign(ROUND, ("#FF8B83", "#DF4150"), lambda i: i.line("M37 37 L63 63 M63 37 L37 63", "#FFFFFF", 8))
def information(): return sign(ROUND, ("#93A4FF", "#5A5FE0"), lambda i: i.line("M50 47 V68", "#FFFFFF", 8).circle(50, 32.5, 5, "#FFFFFF"))
def question(): return sign(ROUND, ("#93A4FF", "#5A5FE0"), lambda i: i.line("M39.500 41 A10.700 10.700 0 1 1 55 50.500 C51.200 52.700 50 54.700 50 58.500", "#FFFFFF", 6.8).circle(50, 69.5, 4.2, "#FFFFFF"))
def lock():
    i = Icon(); i.line("M33 48 V34 A17 17 0 0 1 67 34 V48", "#A3ADBE", 8)
    return i.shadow(lambda f: rect(22, 44, 56, 44, 9, f), opacity=.36).rect(22, 44, 56, 44, 9, i.gradient("#FFD778", "#EDA236")).circle(50, 62, 5.5, "#6B430C").rect(47.5, 63, 5, 13, 2.5, "#6B430C")

# --- The theme

GREEN = ("#4FB183", "#2E8F66", "#A9EBC6", "#5CC193", "#2B8660")
def places():
    out = {"folder": folder(), "folder-open": folder(is_open=True)}
    names = {"documents": "folder-documents", "download": "folder-download folder-downloads", "music": "folder-music", "pictures": "folder-pictures", "videos": "folder-videos",
             "publicshare": "folder-publicshare", "templates": "folder-templates", "home": "user-home folder-home", "desktop": "user-desktop", "games": "folder-games", "apps": "folder-applications", "tools": "folder-utilities"}
    for glyph, name in names.items():
        for n in name.split(): out[n] = folder(GLYPHS[glyph])
    for n in "folder-remote network-workgroup".split(): out[n] = folder(GLYPHS["remote"], GREEN)
    for n in "folder-drag-accept folder-visiting".split(): out[n] = folder(is_open=True)
    return out | {"user-trash": trash(False), "user-trash-full": trash(True), "network-server": server()}

APPS = {
    files: "org.larkspur.Files system-file-manager file-manager", terminal: "org.larkspur.Terminal utilities-terminal", editor: "org.larkspur.TextEditor accessories-text-editor",
    settings: "org.larkspur.Settings preferences-system preferences-desktop", browser: "org.larkspur.Browser web-browser internet-web-browser", calendar: "org.larkspur.Calendar office-calendar x-office-calendar",
    calendar_page: "org.larkspur.Calendar-page", reminders: "org.larkspur.Reminders",
    calculator: "org.larkspur.Calculator accessories-calculator", music: "org.larkspur.Music multimedia-audio-player", video: "org.larkspur.Player multimedia-video-player", photos: "org.larkspur.Photos", books: "org.larkspur.Books", mail: "org.larkspur.Mail internet-mail", snapshots: "org.larkspur.Snapshots", pictures: "org.larkspur.Preview multimedia-photo-viewer image-viewer",
    camera: "org.larkspur.Screenshot applets-screenshooter accessories-screenshot", monitor: "org.larkspur.ActivityMonitor utilities-system-monitor",
    installer: "org.larkspur.Installer", store: "org.larkspur.Software system-software-install", help_: "help-browser system-help", program: "application-default-icon application-x-executable-app", chat: "internet-chat",
    notes: "org.larkspur.Notes accessories-notes", clock: "org.larkspur.Clock preferences-system-time accessories-clock", weather: "org.larkspur.Weather weather-app", dictionary: "org.larkspur.Dictionary accessories-dictionary", fonts: "org.larkspur.Fonts preferences-desktop-font", information: "org.larkspur.SystemInformation hardinfo", disks: "org.larkspur.DiskUtility org.gnome.DiskUtility gnome-disks", logs: "org.larkspur.Logs org.gnome.Logs logview", queue: "org.larkspur.PrintCenter system-config-printer",
    maps: "maps", contacts: "org.larkspur.Contacts x-office-address-book office-address-book"}

TYPES = {
    "text-x-generic text-plain": paper(lines()), "x-office-document application-msword application-rtf": paper(document),
    "x-office-spreadsheet text-csv application-vnd.ms-excel": paper(sheet), "x-office-presentation application-vnd.ms-powerpoint": paper(slides),
    "application-pdf": paper(portable), "image-x-generic": paper(picture), "x-office-drawing image-svg+xml": paper(drawing),
    "audio-x-generic": paper(mark(lambda i: NOTE(i.gradient("#B795FF", "#6C47DC")), 56)), "video-x-generic": paper(film), "package-x-generic application-zip": paper(archive),
    "application-x-deb application-x-rpm": paper(package), "application-x-cd-image application-x-iso9660-image application-x-raw-disk-image": paper(disk),
    "text-html": paper(web), "text-x-source text-xml application-json text-css text-x-csrc text-x-python application-javascript": paper(code), "text-x-script application-x-shellscript": paper(script),
    "font-x-generic": paper(font), "application-x-executable": paper(executable), "text-vcard": paper(contact), "text-calendar": paper(event),
    "message-rfc822 message": paper(message), "application-epub+zip": paper(book), "unknown application-octet-stream": paper(unknown), "text-x-generic-template": paper(lines("#D3D8E2"))}

DEVICES = {"drive-harddisk drive-harddisk-system": drive, "drive-removable-media drive-harddisk-usb": stick, "drive-optical media-optical": disc, "computer video-display": computer,
           "computer-laptop": laptop, "phone": phone, "printer": printer, "audio-speakers audio-card": speaker, "audio-headphones audio-headset": headphones}
SIGNS = {"dialog-warning": warning, "dialog-error": error, "dialog-information": information, "dialog-question": question, "dialog-password changes-prevent": lock}

def theme():
    """What goes into each folder: name to drawing."""
    spread = lambda table: {n: (draw() if callable(draw) else draw) for names, draw in table.items() for n in names.split()}
    return {"apps": {n: draw() for draw, names in APPS.items() for n in names.split()}, "places": places(), "mimetypes": spread(TYPES), "devices": spread(DEVICES), "status": spread(SIGNS)}

def main(to):
    contexts = {"apps": "Applications", "places": "Places", "mimetypes": "MimeTypes", "devices": "Devices", "status": "Status"}
    folders = [f"scalable/{c}" for c in contexts]
    index = "[Icon Theme]\nName=Larkspur\nComment=The icons of Larkspur\nInherits=Adwaita,hicolor\nExample=folder\nDirectories=" + ",".join(folders) + "\n"
    for f in folders: index += f"\n[{f}]\nContext={contexts[f.split('/')[1]]}\nSize=64\nMinSize=16\nMaxSize=1024\nType=Scalable\n"
    for context, icons in theme().items():
        os.makedirs(f"{to}/scalable/{context}", exist_ok=True)
        for name, icon in icons.items():
            with open(f"{to}/scalable/{context}/{name}.svg", "w") as f: f.write(icon.svg())
    with open(f"{to}/index.theme", "w") as f: f.write(index)

if __name__ == "__main__": main(sys.argv[1])

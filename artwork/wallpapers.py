#!/usr/bin/env python3
"""Paints Larkspur's wallpapers: wallpapers.py DIRECTORY [WIDTH [NAME...]]

Every picture is original and computed here. Each comes for the light and for the
dark appearance, as NAME.jpg and NAME-dark.jpg. Colours are mixed in OKLab, where
halfway between two colours also looks like it.
"""
import io, math, os, subprocess, sys
import numpy as np
from PIL import Image, ImageFilter

W, H = 3840, 2400
f32 = np.float32

# --- Colours

def linear(c): return np.where(c <= .04045, c / 12.92, ((c + .055) / 1.055) ** 2.4)
def gamma(c): c = np.clip(c, 0, 1); return np.where(c <= .0031308, c * 12.92, 1.055 * c ** (1 / 2.4) - .055)
M1 = np.array([[.4122214708, .5363325363, .0514459929], [.2119034982, .6806995451, .1073969566], [.0883024619, .2817188376, .6299787005]])
M2 = np.array([[.2104542553, .7936177850, -.0040720468], [1.9779984951, -2.4285922050, .4505937099], [.0257399, .7827717662, -.8086757660]])
M1i, M2i = np.linalg.inv(M1).astype(f32), np.linalg.inv(M2).astype(f32)
def lab(text):
    c = np.array([int(text[i:i + 2], 16) / 255 for i in (1, 3, 5)])
    return (M2 @ np.cbrt(M1 @ linear(c))).astype(f32)
def rgb(image): return gamma(((image @ M2i.T) ** 3) @ M1i.T)

def ramp(t, *stops):
    """Colours along t. A stop is (position, "#colour"); the way between them is smooth."""
    t = np.asarray(t, f32); out = np.zeros(t.shape + (3,), f32)
    ps, cs = [p for p, _ in stops], np.stack([lab(c) for _, c in stops])
    for i in range(3): out[..., i] = np.interp(t, ps, cs[:, i])
    return out
def mix(a, b, t): return a + (b - a) * np.asarray(t, f32)[..., None]
def smooth(a, b, x): t = np.clip((x - a) / (b - a), 0, 1); return t * t * (3 - 2 * t)
def light(image, amount): image = image.copy(); image[..., 0] += amount; return image

# --- Noise

class Noise:
    """Smooth and without end in both directions."""
    def __init__(self, seed): self.r = np.random.default_rng(seed)
    def grid(self, cols, rows, w=None, h=None):
        w, h = w or W, h or H
        small = self.r.uniform(-1, 1, (rows + 3, cols + 3)).astype(f32)
        # A little larger and cut, as the edges are not smooth.
        big = Image.fromarray(small).resize((int(w * (cols + 3) / cols) + 1, int(h * (rows + 3) / rows) + 1), Image.BICUBIC)
        x, y = int(1.5 * w / cols), int(1.5 * h / rows)
        return np.asarray(big.crop((x, y, x + w, y + h)), f32)
    def cloud(self, cols, rows, octaves=4, gain=.5):
        out = np.zeros((H, W), f32); a = 1
        for k in range(octaves): out += a * self.grid(cols << k, rows << k); a *= gain
        return out
    def line(self, points, octaves=4, gain=.45, w=None):
        w = w or W
        out, a = np.zeros(w, f32), 1
        for k in range(octaves):
            n = points << k; p = self.r.uniform(-1, 1, n + 4)
            t = np.arange(w) / w * n + 1; i = t.astype(int); u = t - i
            a0, a1, a2, a3 = p[i - 1], p[i], p[i + 1], p[i + 2]
            out += a * (a1 + .5 * u * (a2 - a0 + u * (2 * a0 - 5 * a1 + 4 * a2 - a3 + u * (3 * (a1 - a2) + a3 - a0)))); a *= gain
        return out

def space():
    """x from 0 to the aspect ratio, y from 0 to 1."""
    y, x = np.mgrid[0:H, 0:W].astype(f32)
    return (x + .5) / H, (y + .5) / H

def warp(image, x, y):
    """The image as seen at other places, in pixels."""
    x, y = np.clip(x, 0, image.shape[1] - 1.001), np.clip(y, 0, image.shape[0] - 1.001)
    i, j = x.astype(np.int32), y.astype(np.int32); u, v = (x - i), (y - j)
    if image.ndim == 3: u, v = u[..., None], v[..., None]
    return (image[j, i] * (1 - u) + image[j, i + 1] * u) * (1 - v) + (image[j + 1, i] * (1 - u) + image[j + 1, i + 1] * u) * v

def soft(a, radius):
    """Blurred by a part of the height."""
    small = max(1, int(radius * H / 6)); im = Image.fromarray(a.astype(f32))
    if small > 1: im = im.resize((max(2, W // small), max(2, H // small)), Image.BOX)
    r = radius * H / small
    a = np.asarray(im, f32)
    for axis in (0, 1):
        n = int(r * 3); k = np.exp(-np.arange(-n, n + 1) ** 2 / (2 * r * r)); k /= k.sum()
        pad = [(n, n) if q == axis else (0, 0) for q in (0, 1)]
        p = np.pad(a, pad, mode="edge"); a = np.apply_along_axis(lambda v: np.convolve(v, k, "valid"), axis, p)
    return np.asarray(Image.fromarray(a.astype(f32)).resize((W, H), Image.BICUBIC), f32)

def svg(body):
    """Drawn by librsvg on the size of the picture, where the height is 1000. Colour and cover."""
    w = 1000 * W / H
    text = f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" viewBox="0 0 {w} 1000">{body}</svg>'
    png = subprocess.run(["rsvg-convert", "--unlimited"], input=text.encode(), stdout=subprocess.PIPE, check=True).stdout
    a = np.asarray(Image.open(io.BytesIO(png)).convert("RGBA"), f32) / 255
    return a[..., :3], a[..., 3]
def to_lab(c): return (np.cbrt(linear(c).astype(f32) @ M1.T.astype(f32)) @ M2.T.astype(f32)).astype(f32)

# --- Pictures

def stars(image, y, below, amount=900):
    # Random by themselves, so that the land is the same by day and by night.
    r = np.random.default_rng(3); sky = np.zeros((H, W), f32)
    for _ in range(amount):
        sx, sy, m = r.uniform(0, W), r.uniform(0, H * below), r.pareto(2.6) * .13 + .06
        s = (.55 + min(m, 1) * .9) * H / 2400; n = int(4 * s) + 2; i, j = int(sx), int(sy)
        if not (n < i < W - n and n < j < H - n): continue
        yy, xx = np.mgrid[j - n:j + n + 1, i - n:i + n + 1]
        sky[j - n:j + n + 1, i - n:i + n + 1] += min(m, 1) * np.exp(-((xx - sx) ** 2 + (yy - sy) ** 2) / (2 * s * s))
    return light(image, np.clip(sky, 0, 1) * .75 * (1 - smooth(below * .55, below, y)))

def blossom(x, y, r, turn, colors, squash=1.0):
    """Five petals around a pale middle, as a larkspur has."""
    outer, inner, eye = colors
    petal = "M0 0 C-.55 -.22 -.62 -.86 -.16 -1 Q0 -.9 .16 -1 C.62 -.86 .55 -.22 0 0 Z"
    out = "".join(f'<path d="{petal}" transform="rotate({k * 72})" fill="{outer if k % 2 else inner}"/>' for k in range(5))
    out += f'<path d="M0 -.34 L.1 -.1 L.32 -.1 L.15 .06 L.2 .3 L0 .16 L-.2 .3 L-.15 .06 L-.32 -.1 L-.1 -.1 Z" fill="{eye}"/>'
    return f'<g transform="translate({x:.1f} {y:.1f}) rotate({turn:.0f}) scale({r:.2f} {r * squash:.2f})">{out}</g>'

def spire(r, x, foot, top, size, tones, stem, lean):
    """A larkspur: blossoms close together, smaller to the tip, and buds at the end."""
    out, n = "", int((foot - top) * .78 / (size * .62))
    at = lambda t: (x + lean * t * t, foot - (foot - top) * t)
    points = [at(k / 12) for k in range(13)]
    out += f'<path d="M{" L".join(f"{a:.1f} {b:.1f}" for a, b in points)}" fill="none" stroke="{stem}" stroke-width="{size * .2:.1f}" stroke-linecap="round"/>'
    for k in range(5):
        a, b = at(.02 + k * .05); side = -1 if k % 2 else 1; l = size * r.uniform(1.6, 2.6)
        out += f'<path d="M{a:.1f} {b:.1f} q{side * l * .6:.1f} {-l * .7:.1f} {side * l:.1f} {-l * .35:.1f} q{-side * l * .5:.1f} {l * .05:.1f} {-side * l:.1f} {l * .35:.1f}" fill="{stem}"/>'
    for k in range(n):
        t = .25 + .75 * k / n; a, b = at(t); s = size * (1 - .78 * ((t - .25) / .75) ** 1.5); tone = tones[int(r.integers(len(tones)))]
        if t > .9: out += f'<ellipse cx="{a + r.uniform(-.3, .3) * s:.1f}" cy="{b:.1f}" rx="{s * .62:.1f}" ry="{s * .85:.1f}" fill="{tone[0]}"/>'; continue
        for side in (-1, 1, 0):
            out += blossom(a + (side * .62 + r.uniform(-.15, .15)) * s, b + r.uniform(-.25, .25) * s, s * r.uniform(.78, .98), r.uniform(0, 72), tone, r.uniform(.72, 1))
    return out

def larkspur(dark, parts=None):
    """Evening hills behind a meadow of the flower that gave the system its name.
    What moves in scenes.py is kept apart in `parts`."""
    noise = Noise(11); x, y = space(); a = W / H; r = noise.r
    sx, sy = (.70 * a, .205) if dark else (.66 * a, .40)
    if dark: image = ramp(y, (0, "#0B1030"), (.25, "#1B2257"), (.48, "#4A3F80"), (.60, "#8A5C8F"), (1, "#8A5C8F"))
    else: image = ramp(y, (0, "#5C7FD0"), (.2, "#8FA5E2"), (.38, "#D9BEDC"), (.5, "#FFD2B4"), (.58, "#FFE3BE"), (1, "#FFE3BE"))
    plain = image
    if dark: image = stars(image, y, .62)
    if parts is not None: parts["stars"] = image[..., 0] - plain[..., 0]; image = plain
    cloud = noise.cloud(3, 14, 5, .55)
    veil = smooth(.1, 1.1, cloud + .25) * smooth(.04, .2, y) * (1 - smooth(.42, .58, y))
    if parts is None: image = mix(image, lab("#7C659F" if dark else "#FFEADC"), veil * (.32 if dark else .62))
    else: parts["cloud"] = cloud
    d = np.hypot(x - sx, y - sy)
    if dark:
        image = mix(image, lab("#B9B5E8"), np.exp(-d * 9) * .5)
        image = mix(image, lab("#F7F1E6"), smooth(.0375, .0365, d))
    else:
        image = mix(image, lab("#FFF4D6"), np.exp(-d * 4.2) * .85); image = mix(image, lab("#FFFBEF"), smooth(.043, .0415, d))
    if parts is not None: parts["sky"], land = image, np.zeros((H, W), f32)
    far, near = ("#75578F", "#12143A") if dark else ("#C9A6D2", "#3D3F86")
    mist = "#9A6C9A" if dark else "#FFDCC6"
    n = 6
    for k in range(n):
        t = k / (n - 1)
        ridge = .555 + .062 * k + noise.line(2 + k // 2, 5, .42) * (.062 - .004 * k) + .02 * math.sin(k * 2.1)
        edge = y - ridge[None, :]
        tone = ramp(np.full(1, t), (0, far), (1, near))[0]
        shade = mix(np.broadcast_to(tone, image.shape), lab(mist), smooth(0, .20, edge) * (.62 - .42 * t))
        # The side that faces the light is brighter.
        slope = np.gradient(ridge) * H; lit = np.clip(-slope * np.tanh((np.arange(W) / H - sx) * 4), -.4, .4)[None, :] * np.exp(-np.clip(edge, 0, 1) * 26)
        shade = light(shade, lit * (.05 if dark else .075))
        image = mix(image, shade, smooth(-.7 / H, .7 / H, edge))
        if parts is not None: land = np.maximum(land, smooth(-.7 / H, .7 / H, edge))
    if parts is not None: parts["land"], parts["rows"] = (image, land), []
    tones = [("#6A5BE2", "#8577F2", "#F3F0FF"), ("#5446C4", "#7264E4", "#E9E4FF"), ("#8C6CE8", "#A88BF6", "#FFF6FF"), ("#4C62D8", "#6C82F0", "#F0F4FF"), ("#B07BE0", "#CC9AF0", "#FFF8FF")]
    if dark: tones = [("#3B3398", "#4B42B4", "#A79FE6"), ("#2F2A80", "#3E379C", "#8F88D6"), ("#513C9C", "#654DB6", "#BDA9EE"), ("#2C3A92", "#3B4CAE", "#97A6E8")]
    # Three rows; the first and the last are out of focus.
    for blur, size, top, spread, count, dim in ((3.2, 6.5, .83, .05, 130, .5), (0, 12, .72, .10, 62, .14), (13, 34, .66, .16, 13, 0)):
        body = ""
        for k in sorted(range(count), key=lambda _: r.random()):
            px = (k + r.uniform(-.1, 1.1)) / count * a * 1000
            # They leave the middle free, where windows and the Dock are.
            middle = 1 - abs(px / (a * 500) - 1); peak = (top + middle * (.16 if count < 100 else .05) + r.uniform(-spread, spread)) * 1000
            if count == 13 and middle > .42: continue
            body += spire(r, px, 1040, peak, size * r.uniform(.85, 1.15), tones, "#1B2A4C" if dark else "#3C6B66", r.uniform(-30, 30) * size / 14)
        c, cover = svg(body)
        if blur:
            p = np.dstack([c * cover[..., None], cover]); b = Image.fromarray((np.clip(p, 0, 1) * 255).astype(np.uint8), "RGBA").filter(ImageFilter.GaussianBlur(blur * H / 2400 * 1.4))
            p = np.asarray(b, f32) / 255; cover = p[..., 3]; c = np.clip(p[..., :3] / np.maximum(cover, 1e-3)[..., None], 0, 1)
        c = mix(to_lab(c), lab(near if dark else "#8C86CC"), np.full(y.shape, dim))
        if parts is not None: parts["rows"].append((c, cover, top)); continue
        image = mix(image, c, cover)
    return light(image, -.10 * smooth(.8, 1.02, y))

def petals(dark):
    """Large petals that the light falls through."""
    noise = Noise(5); x, y = space(); a = W / H
    image = ramp(np.clip(y * .7 + x / a * .3, 0, 1), *(((0, "#0C0B26"), (.5, "#171440"), (1, "#2A1B52")) if dark else ((0, "#E9E6FF"), (.5, "#DCE2FF"), (1, "#FFE4EA"))))
    cx, cy = .5 * a, 1.16
    tones = ("#2B2482", "#4B3BC4", "#7A5BE8", "#C06BD8", "#F08A9E") if dark else ("#6E63F0", "#8E86FF", "#B3A2FF", "#E0A6F2", "#FFB7B4")
    order = [(-78, 1.12, 0), (78, 1.12, 0), (-52, 1.22, 1), (52, 1.22, 1), (-27, 1.2, 2), (27, 1.2, 2), (0, 1.12, 3)]
    for turn, length, k in order:
        c, s = math.cos(math.radians(turn)), math.sin(math.radians(turn)); u, v = (x - cx) * c + (y - cy) * s, (x - cx) * s - (y - cy) * c
        v = v / length; wide = .40 * np.sqrt(np.clip(np.sin(np.pi * np.clip(v, 0, 1) ** .82), 0, 1)) * (1 - .12 * smooth(.86, 1, v))
        e = (wide - np.abs(u)) / .40; inside = np.where((v > 0) & (v < 1), e, -1)
        cover = smooth(0, 2.2 / H, inside * .4) * .86
        t = np.clip(v, 0, 1); body = ramp(t * .75 + k * .085, (0, tones[0]), (.3, tones[1]), (.55, tones[2]), (.8, tones[3]), (1, tones[4]))
        # A fold along the middle, veins, and an edge that is thin and bright.
        body = light(body, .05 * np.exp(-(u / .03) ** 2) - .06 * np.exp(-((u - .05) / .07) ** 2))
        body = light(body, .010 * np.sin(u / (np.maximum(wide, .02)) * 34) * smooth(.1, .5, t) * smooth(0, .25, inside))
        body = light(body, (.12 if dark else .10) * np.exp(-np.clip(inside, 0, 1) * 16))
        shadow = soft(np.clip(cover, 0, 1), .028); image = light(image, -(.16 if dark else .10) * shadow * (1 - cover))
        image = mix(image, body, cover)
    glow = np.exp(-(((x - cx) / .55) ** 2 + ((y - 1.02) / .34) ** 2))
    return mix(image, lab("#FFD9A8" if not dark else "#FF9E8C"), glow * (.55 if not dark else .42))

def silk(dark):
    """Cloth in slow folds."""
    noise = Noise(23); x, y = space(); a = W / H
    n1, n2 = noise.cloud(2, 2, 2, .35), noise.cloud(2, 2, 2, .35)
    s = x * .72 + y * .95 + n1 * .20; phase = s * 9.2 + n2 * 1.35
    height = np.sin(phase) + .42 * np.sin(phase * 2.07 + n1 * 2.2 + 1) + .14 * np.sin(phase * 4.3 + n2 * 4)
    gy, gx = np.gradient(height); k = H / 2400 * 190 / 1
    nx, ny = -gx * k, -gy * k; l = 1 / np.sqrt(nx * nx + ny * ny + 1)
    shine = np.clip((-.52 * nx - .62 * ny + .58) * l, 0, 1)
    along = np.clip((x / a * .62 + y * .38) + n1 * .10, 0, 1)
    if dark: body = ramp(along, (0, "#0F2A52"), (.35, "#26307E"), (.65, "#57318F"), (1, "#8A2F6E"))
    else: body = ramp(along, (0, "#5CC9E8"), (.33, "#7E9BFA"), (.66, "#C08BF2"), (1, "#FF9DB0"))
    body = light(body, (shine - .56) * (.42 if dark else .34) + .035 * height)
    return mix(body, lab("#D8D4FF" if dark else "#FFFFFF"), smooth(.86, 1, shine) * (.30 if dark else .55))

def dunes(dark):
    """Sand, wind and low light."""
    noise = Noise(31); x, y = space(); a = W / H
    if dark: image = ramp(y, (0, "#0A1430"), (.3, "#1D2B5C"), (.5, "#4C4A82"), (1, "#4C4A82"))
    else: image = ramp(y, (0, "#6FB7E6"), (.25, "#A9D6EE"), (.46, "#FBE6CF"), (1, "#FBE6CF"))
    if dark: image = stars(image, y, .5, 700)
    sun, shade, haze = ("#7F78B4", "#1B2048", "#54508A") if dark else ("#FFC98F", "#B8604F", "#FBDCC0")
    grain = noise.r.normal(0, 1, (H, W)).astype(f32)
    for k in range(6):
        t = k / 5; base = .46 + .105 * k
        crest = base + noise.line(2, 3, .34) * (.05 + .035 * t); e = y - crest[None, :]
        # A second line runs down from the crest and parts sun from shade.
        deep = np.sqrt(np.clip(e, 0, 1) + .0004)
        swing = np.sin(deep * (15 - 5 * t) + k * 1.7) * .20 * smooth(0, .25, deep) + noise.grid(5, 5) * .10
        part = np.sin(x * (2.7 - .8 * t) + k * 1.9 + deep * 2.2 + swing * 2) + .10
        # Sharp at the crest, softer further down, where the sand is rounder.
        part = smooth(-1, 1, part / (.02 + .9 * np.clip(e, 0, 1) ** .8))
        body = mix(np.broadcast_to(lab(shade), image.shape), lab(sun), part * .92 + .04)
        wave = np.sin((e * 60 + x * 9 * (1 if k % 2 else -1) + noise.cloud(3, 4, 3) * 1.7) * (5.2 - 2.7 * t))
        body = light(body, wave * .0075 * smooth(0, .05, e) * (.35 + t) + grain * .004 * t)
        body = mix(body, lab(haze), np.full(y.shape, .58 * (1 - t) ** 1.3)); body = light(body, .05 * np.exp(-np.clip(e, 0, 1) * 130) * part)
        image = mix(image, body, smooth(-.8 / H, .8 / H, e))
    return light(image, -.05 * smooth(.75, 1.05, y))

def aurora(dark):
    """Curtains of light over a lake; by day, high clouds."""
    noise = Noise(47); x, y = space(); a = W / H; shore = .735
    up = np.where(y < shore, y, 2 * shore - y)
    if dark: sky = ramp(up, (0, "#050B1F"), (.4, "#0B1C3C"), (.72, "#14385A"), (1, "#14385A"))
    else: sky = ramp(up, (0, "#4E93DC"), (.35, "#8FC3F0"), (.73, "#EAF4F6"), (1, "#EAF4F6"))
    land, noise = noise, Noise(48)
    if dark: sky = stars(sky, y, .66, 1100)
    else:
        # Wisps that the wind pulls along, smaller and flatter near the horizon.
        near = 1 / np.maximum(shore + .06 - up, .06); u, v = (x - a / 2) * near * .42 + 4, near * .55
        tile = noise.cloud(5, 7, 6, .56); pull = noise.grid(4, 4) * .05
        wisps = warp(tile, ((u * .13 + v * .05 + pull) % 1) * (W - 2), ((v * .23 + pull * .6) % 1) * (H - 2))
        sky = mix(sky, lab("#FFFFFF"), smooth(-.05, 1.25, wisps) * .85 * smooth(0, .12, shore - up))
    rows = np.arange(W) / H
    for k, (c1, c2, at) in enumerate((("#45F0B0", "#7C6BFF", .44), ("#36D6D0", "#C569F0", .34), ("#7BF59A", "#3FA8F5", .54)) if dark else ()):
        # A curtain hangs from a line that wanders; its rays stand upright.
        line = at + noise.line(2, 3, .4) * .085 + .07 * np.sin(rows * 3.1 + k * 2)
        rays = .62 + .38 * noise.line(34, 4, .62); broad = np.clip(.62 + .55 * noise.line(3, 2, .5), .08, 1.2)
        h = line[None, :] - up + noise.grid(26, 5) * .004
        curtain = np.where(h > 0, np.exp(-np.maximum(h, 0) / (.15 + .07 * rays)[None, :]), np.exp(-(h / .014) ** 2)) * (rays * broad)[None, :]
        curtain = np.clip(soft(curtain, .0022), 0, 1.3)
        tone = ramp(np.clip(h / .34, 0, 1), (0, c1), (.45, c1), (1, c2))
        sky = mix(sky, tone, np.clip(curtain * .72, 0, .9))
        sky = mix(sky, lab(c1), np.clip(soft(curtain, .05), 0, 1) * .20)
    # The lake shows it again, broken by small waves.
    py = np.arange(H, dtype=f32)[:, None] * np.ones((1, W), f32); px = np.ones((H, 1), f32) * np.arange(W, dtype=f32)[None, :]
    depth = np.clip((y - shore) / (1 - shore), 0, 1); ripple = noise.grid(16, 190) * .6 + noise.grid(34, 420) * .4
    lake = warp(sky, px + ripple * 16 * H / 2400 * (1 + 3 * depth), np.clip(py + ripple * (6 + 46 * depth) * H / 2400, shore * H + 1, H - 2))
    lake = light(mix(lake, lab("#071A33" if dark else "#5E9CCB"), .22 + .34 * depth), ripple * .016)
    image = mix(sky, lake, smooth(shore - .5 / H, shore + .5 / H, y))
    for k, (tall, tone) in enumerate(((.085, "#12304E" if dark else "#8FB0CC"), (.048, "#071526" if dark else "#3E6784"))):
        ridge = np.abs(land.line(5 + k * 3, 6, .52)) * tall + .012 + .01 * k
        edge = ridge[None, :] - (shore - y); mirror = ridge[None, :] * .92 - (y - shore) + ripple * .012 * (1 + 2 * depth)
        image = mix(image, lab(tone), smooth(-.8 / H, .8 / H, edge) * (y <= shore)); image = mix(image, lab(tone), smooth(-.004, .004, mirror) * (y > shore) * .78)
    return image

def prism(dark):
    """Soft fields of colour, for those who like it quiet."""
    noise = Noise(61); x, y = space(); a = W / H
    wx, wy = x + .18 * noise.cloud(2, 1, 2, .4), y + .18 * noise.cloud(2, 1, 2, .4)
    spots = (((.12, .15), "#3450C8", "#7FB2FF"), ((.95, .05), "#5A35B0", "#C6B4FF"), ((1.5, .30), "#B0417F", "#FFB5CB"), ((.30, .95), "#147C86", "#8FE6D8"), ((1.0, .80), "#1B1F58", "#FFF0DC"), ((1.55, 1.0), "#C45A4A", "#FFC79A"))
    total, out = np.zeros((H, W), f32), np.zeros((H, W, 3), f32)
    for (sx, sy), night, day in spots:
        w = 1 / (((wx - sx) ** 2 + (wy - sy) ** 2) + .035) ** 1.7; total += w; out += w[..., None] * lab(night if dark else day)
    return light(out / total[..., None], -.06 if dark else 0)

PICTURES = {"Larkspur": larkspur, "Petals": petals, "Silk": silk, "Dunes": dunes, "Aurora": aurora, "Prism": prism}

def main(to, width=3840, *names):
    global W, H
    W = int(width); H = W * 5 // 8; os.makedirs(to, exist_ok=True)
    for name in names or PICTURES:
        for dark in (False, True):
            image = rgb(PICTURES[name](dark))
            # A trace of grain, so that slow changes of colour do not show steps.
            image += np.random.default_rng(1).triangular(-1, 0, 1, (H, W, 1)) * 1.1 / 255
            Image.fromarray((np.clip(image, 0, 1) * 255 + .5).astype(np.uint8)).save(f"{to}/{name}{'-dark' if dark else ''}.jpg", quality=93, subsampling=0)

if __name__ == "__main__": main(*sys.argv[1:])

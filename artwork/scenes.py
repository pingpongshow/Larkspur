#!/usr/bin/env python3
"""Paints Larkspur's wallpapers that move: scenes.py DIRECTORY [WIDTH [NAME...]]

Each is a film without a seam, NAME.mp4 and NAME-dark.mp4, and its first picture as
NAME.jpg and NAME-dark.jpg. Needs ffmpeg with x264.
"""
import math, os, subprocess, sys
from concurrent.futures import ProcessPoolExecutor
import numpy as np
from PIL import Image
import wallpapers as w
from wallpapers import f32, lab, light, mix, ramp, smooth

RATE = 30
TAU = 2 * math.pi

def wave(t, times, phase=0):
    """Goes up and down a whole number of times, so that the end meets the beginning."""
    return np.sin(TAU * times * t + phase)

def shifted(image, dx):
    """The image with every pixel taken from dx further right."""
    high, wide = image.shape[:2]
    x = np.clip(np.arange(wide, dtype=f32)[None, :] + dx, 0, wide - 1.001)
    i = x.astype(np.int32); u = x - i
    at = (np.arange(high, dtype=np.int32)[:, None] * wide + i).ravel()
    flat = image.reshape(high * wide, -1)
    a, b = flat[at], flat[at + 1]
    return (a + (b - a) * u.reshape(-1, 1)).reshape(image.shape)

class Meadow:
    """The evening meadow, with wind in the flowers and slow clouds."""
    seconds = 24
    def __init__(self, dark):
        parts = {}; w.larkspur(dark, parts)
        x, y = w.space(); self.x, self.y = x, y
        self.dark, self.sky = dark, w.rgb(parts["sky"])
        self.stars = w.rgb(light(parts["sky"], parts["stars"])) - self.sky if dark else None
        self.phase = w.Noise(7).grid(90, 56) * 9
        # Clouds that pass need more than the width of the screen: mirrored, they go on.
        cloud = parts["cloud"]; self.cloud = np.concatenate([cloud, cloud[:, ::-1]], axis=1)
        self.where = smooth(.04, .2, y) * (1 - smooth(.42, .58, y)) * (.32 if dark else .62)
        self.tint = w.rgb(lab("#7C659F" if dark else "#FFEADC"))
        land, cover = parts["land"]; self.land = np.dstack([w.rgb(land) * cover[..., None], cover])
        self.rows = [(np.dstack([w.rgb(c) * a[..., None], a]).astype(f32), top) for c, a, top in parts["rows"]]
        self.fade = (1 - .30 * smooth(.8, 1.02, y))[..., None]

    def clouds(self, t):
        """One drift fades into the next, which is half a film behind."""
        def drift(part):
            at = int((.10 * part) * w.W)
            return self.cloud[:, at:at + w.W]
        a, b = t % 1, (t + .5) % 1; share = .5 - .5 * math.cos(TAU * a)
        # Two that are mixed have less contrast than one.
        both = (drift(a) * share + drift(b) * (1 - share)) / math.sqrt(share ** 2 + (1 - share) ** 2)
        return smooth(.1, 1.1, both + .25) * self.where

    def frame(self, t):
        image = self.sky
        if self.dark: image = image + self.stars * (.74 + .26 * np.sin(TAU * 5 * t + self.phase))[..., None]
        image = image + (self.tint - image) * self.clouds(t)[..., None]
        image = image * (1 - self.land[..., 3:]) + self.land[..., :3]
        for k, (row, top) in enumerate(self.rows):
            # The foot stands still; the tips go furthest. Gusts come across from the left.
            up = np.clip((1.04 - self.y) / (1.04 - top + .12), 0, 1.4) ** 1.7; far = (.0022, .0052, .0105)[k]
            gust = .62 + .38 * np.sin(TAU * t * 2 - self.x * 2.1 + k)
            lean = np.sin(TAU * t * (6, 5, 4)[k] - self.x * (7, 5, 3.2)[k] + k * 2) * .62 + np.sin(TAU * t * (11, 9, 7)[k] - self.x * (15, 11, 6)[k]) * .2 - .55
            p = shifted(row, up * gust * lean * far * w.H)
            image = image * (1 - p[..., 3:]) + p[..., :3]
        return image * self.fade

class Flow:
    """Cloth that waves go through."""
    seconds = 30
    def __init__(self, dark):
        noise = w.Noise(23); x, y = w.space(); a = w.W / w.H
        self.dark, self.n1, self.n2 = dark, noise.cloud(2, 2, 2, .35), noise.cloud(2, 2, 2, .35)
        self.n3 = noise.cloud(2, 2, 2, .35)
        self.s = x * .72 + y * .95 + self.n1 * .20; self.across = x / a * .62 + y * .38
        self.stops = ((0, "#0F2A52"), (.35, "#26307E"), (.65, "#57318F"), (1, "#8A2F6E")) if dark else ((0, "#5CC9E8"), (.33, "#7E9BFA"), (.66, "#C08BF2"), (1, "#FF9DB0"))

    def frame(self, t):
        n1, n2 = self.n1 + self.n3 * .16 * wave(t, 1), self.n2 + self.n3 * .30 * wave(t, 1, 1.6)
        phase = self.s * 9.2 + n2 * 1.35
        height = np.sin(phase - TAU * t) + .42 * np.sin(phase * 2.07 + n1 * 2.2 + 1 - TAU * 2 * t) + .14 * np.sin(phase * 4.3 + n2 * 4 - TAU * 3 * t)
        gy, gx = np.gradient(height); k = w.H / 2400 * 190
        nx, ny = -gx * k, -gy * k; l = 1 / np.sqrt(nx * nx + ny * ny + 1)
        shine = np.clip((-.52 * nx - .62 * ny + .58) * l, 0, 1)
        body = ramp(np.clip(self.across + n1 * .10, 0, 1), *self.stops)
        body = light(body, (shine - .56) * (.35 if self.dark else .34) + .035 * height)
        return w.rgb(mix(body, lab("#D8D4FF" if self.dark else "#FFFFFF"), smooth(.86, 1, shine) * (.30 if self.dark else .55)))

class Drift:
    """Fields of colour that go around each other."""
    seconds = 40
    spots = (((.12, .15), "#3450C8", "#7FB2FF"), ((.95, .05), "#5A35B0", "#C6B4FF"), ((1.5, .30), "#B0417F", "#FFB5CB"),
             ((.30, .95), "#147C86", "#8FE6D8"), ((1.0, .80), "#1B1F58", "#FFF0DC"), ((1.55, 1.0), "#C45A4A", "#FFC79A"))
    def __init__(self, dark):
        noise = w.Noise(61); self.dark = dark
        # It has no edges, so a small one is painted and made larger.
        step = max(1, w.W // 640); x, y = w.space(); n = [noise.cloud(2, 1, 2, .4) for _ in range(4)]
        self.x, self.y, *self.n = (v[step // 2::step, step // 2::step] for v in (x, y, *n))

    def frame(self, t):
        n = self.n; a, b = wave(t, 1), wave(t, 1, TAU / 4)
        wx, wy = self.x + .18 * (n[0] + .7 * (a * n[2] + b * n[3])), self.y + .18 * (n[1] + .7 * (b * n[2] - a * n[3]))
        total, out = np.zeros(wx.shape, f32), np.zeros(wx.shape + (3,), f32)
        for k, ((sx, sy), night, day) in enumerate(self.spots):
            turn = 1 if k % 2 else -1
            sx, sy = sx + .24 * wave(t, turn, k * 1.3), sy + .17 * wave(t, turn, k * 1.3 + TAU / 4)
            near = 1 / (((wx - sx) ** 2 + (wy - sy) ** 2) + .035) ** 1.7
            total += near; out += near[..., None] * lab(night if self.dark else day)
        small = w.rgb(light(out / total[..., None], -.06 if self.dark else 0)).astype(f32)
        return np.dstack([np.asarray(Image.fromarray(small[..., i]).resize((w.W, w.H), Image.BICUBIC)) for i in range(3)])

SCENES = {"Meadow": Meadow, "Flow": Flow, "Drift": Drift}

def begin(name, dark, wide, high):
    global scene, grain
    w.W, w.H = wide, high
    scene = SCENES[name](dark)
    # The same in all pictures: it hides steps in the sky, and costs next to nothing.
    grain = np.random.default_rng(1).triangular(-1, 0, 1, (high, wide, 1)).astype(f32) * 1.1 / 255
def paint(t): return (np.clip(scene.frame(t) + grain, 0, 1) * 255 + .5).astype(np.uint8).tobytes()

def main(to, width=2560, *names):
    wide = int(width); high = wide * 5 // 8; os.makedirs(to, exist_ok=True)
    count = min(os.cpu_count() or 1, 10)
    for name in names or SCENES:
        for dark in (False, True):
            path = f"{to}/{name}{'-dark' if dark else ''}"; total = SCENES[name].seconds * RATE
            film = subprocess.Popen(["ffmpeg", "-y", "-v", "error", "-f", "rawvideo", "-pix_fmt", "rgb24", "-s", f"{wide}x{high}", "-r", str(RATE), "-i", "-",
                "-vf", "scale=out_color_matrix=bt709:out_range=tv,format=yuv420p", "-c:v", "libx264", "-preset", "slow", "-crf", "20", "-tune", "animation",
                "-x264-params", "aq-mode=3:open-gop=0:keyint=240", "-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709", "-color_range", "tv",
                "-movflags", "+faststart", path + ".mp4"], stdin=subprocess.PIPE)
            with ProcessPoolExecutor(count, initializer=begin, initargs=(name, dark, wide, high)) as pool:
                # A few at a time, as they are large.
                for start in range(0, total, count * 2):
                    for k, data in enumerate(pool.map(paint, [n / total for n in range(start, min(total, start + count * 2))])):
                        if start + k == 0: Image.frombytes("RGB", (wide, high), data).save(path + ".jpg", quality=93, subsampling=0)
                        film.stdin.write(data)
            film.stdin.close()
            if film.wait(): sys.exit(f"{path} could not be written")

if __name__ == "__main__": main(*sys.argv[1:])

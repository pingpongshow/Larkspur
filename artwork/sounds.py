#!/usr/bin/env python3
"""Makes Larkspur's sounds: sounds.py DIRECTORY writes a freedesktop sound theme there.

Every sound is original and computed here, mostly from struck bars, as in a
kalimba or a glockenspiel, in D major so that they go together. Needs oggenc.
"""
import io, os, subprocess, sys, wave
import numpy as np

RATE = 48000
NOTE = {n: 440 * 2 ** (k / 12) for k, n in enumerate("A Bb B C Db D Eb E F Gb G Ab".split())}
def hz(name):
    """`D5` and the like; C begins an octave."""
    note, octave = name[:-1], int(name[-1]); f = NOTE[note] * 2 ** (octave - 4)
    return f / 2 if note not in ("A", "Bb", "B") else f
def seconds(n): return np.arange(int(n * RATE)) / RATE
def fade(t, rise=.002): return np.clip(t / rise, 0, 1) ** 2 * (3 - 2 * np.clip(t / rise, 0, 1))

# --- Instruments. Each returns one channel.

def struck(f, modes, length, bright=1.0, rise=.0015):
    """Partials that die away, the high ones first. A mode is (ratio, strength, time to fall to a third)."""
    t = seconds(length); out = np.zeros_like(t)
    for ratio, strength, last in modes:
        if f * ratio < RATE * .45: out += strength * bright ** (ratio - 1) * np.exp(-t / last) * np.sin(2 * np.pi * f * ratio * t)
    # Cut off while it still sounds, it would click.
    return out * fade(t, rise) * fade(length - t, length * .45)
def kalimba(f, length=1.4, bright=.96): return struck(f, [(1, 1, .42), (2.0, .16, .22), (3.01, .05, .12), (5.42, .16, .05), (9.1, .05, .02)], length, bright, .003) + .05 * knock(f, length)
def glass(f, length=2.2): return struck(f, [(1, 1, .70), (1.003, .35, .75), (2.76, .34, .26), (5.40, .15, .11), (8.93, .05, .05)], length)
def bell(f, length=2.6): return struck(f, [(.5, .25, 1.1), (1, 1, .85), (1.19, .34, .6), (1.5, .16, .5), (2.0, .42, .5), (2.74, .18, .3), (3.0, .12, .28), (4.1, .08, .16)], length)
def wood(f, length=.5): return struck(f, [(1, 1, .060), (2.57, .45, .030), (4.95, .22, .015), (7.9, .08, .008)], length, 1, .0006) + .22 * knock(f, length)
def knock(f, length, seed=1):
    t = seconds(length); return band(np.random.default_rng(seed).normal(0, 1, t.size), f * .8, min(f * 5, 9000)) * np.exp(-t / .006)
def drop(f, length=.7, up=1.9):
    """A drop in water: a bubble whose note rises."""
    t = seconds(length); pitch = f * (1 + (up - 1) * (1 - np.exp(-t / .045)))
    return np.sin(2 * np.pi * np.cumsum(pitch) / RATE) * np.exp(-t / .085) * fade(t, .004)
def pad(f, length, rise, fall, voices=5, seed=2):
    """Many strings at once, soft."""
    t = seconds(length); r = np.random.default_rng(seed); out = np.zeros_like(t)
    for _ in range(voices):
        detune, phase = 1 + r.normal(0, .0016), r.uniform(0, 6.28)
        for k in range(1, 9): out += np.sin(2 * np.pi * f * detune * k * t + phase * k + .3 * np.sin(2 * np.pi * .7 * t + phase)) / k ** 1.9
    return out / voices * np.clip(t / rise, 0, 1) ** 1.6 * np.clip((length - t) / fall, 0, 1) ** 2

# --- Working on sounds

def band(x, low, high):
    """Only what lies between two frequencies, with soft edges."""
    s = np.fft.rfft(x); f = np.fft.rfftfreq(x.size, 1 / RATE)
    return np.fft.irfft(s * (1 / np.sqrt(1 + (low / np.maximum(f, 1)) ** 6)) * (1 / np.sqrt(1 + (f / high) ** 6)), x.size)
def mix(*parts):
    """Parts are (start, strength, place from -1 at the left to 1, sound). Returns two channels."""
    n = max(int(at * RATE) + s.shape[-1] for at, _, _, s in parts); out = np.zeros((2, n))
    for at, strength, place, s in parts:
        i = int(at * RATE); a = (place + 1) * np.pi / 4
        out[0, i:i + s.size] += s * strength * np.cos(a) * 1.414; out[1, i:i + s.size] += s * strength * np.sin(a) * 1.414
    return out
def room(x, size=.5, wet=.16, dark=5200):
    """A small room around it."""
    n = int(size * RATE); r = np.random.default_rng(9); t = np.arange(n) / RATE; total = x.shape[1] + n
    out = np.pad(x, ((0, 0), (0, n))).astype(float)
    for c in range(2):
        tail = band(r.normal(0, 1, n), 220, dark) * np.exp(-t / (size / 5)) * np.clip((t - .006) / .012, 0, 1); tail /= np.sqrt((tail ** 2).sum())
        out[c] += wet * np.fft.irfft(np.fft.rfft(x[c], total * 2) * np.fft.rfft(tail, total * 2))[:total]
    return out
def paper(length, grains, seed, shape, low=900, high=9000):
    """Paper that is crushed: many small cracks. `shape` says how dense along the way."""
    r = np.random.default_rng(seed); out = np.zeros((2, int(length * RATE))); t = seconds(.05)
    for _ in range(grains):
        at = r.uniform(0, 1)
        if r.uniform() > shape(at): continue
        i = int(at * (length - .06) * RATE); f = np.exp(r.uniform(np.log(low), np.log(high))); last = r.uniform(.0008, .006)
        crack = band(r.normal(0, 1, t.size), f * .6, f * 1.7) * np.exp(-t / last) * r.pareto(2.2) * .5; place = r.uniform(.25, .75)
        out[0, i:i + t.size] += crack * (1 - place); out[1, i:i + t.size] += crack * place
    return out
def finish(x, loudness=-23.0, peak=-3.0):
    """Trims the silence at the end and sets how loud it seems. Short sounds may be a little stronger."""
    level = np.abs(x).max(0); last = np.nonzero(level > level.max() * 10 ** (-58 / 20))[0][-1]
    x = x[:, :min(last + 1, x.shape[1])]; n = min(int(.02 * RATE), x.shape[1] // 4); x[:, -n:] *= np.linspace(1, 0, n) ** 2
    heard = np.stack([band(c, 180, 9000) for c in x]); size = int(.12 * RATE); power = np.convolve((heard ** 2).mean(0), np.ones(size) / size, "full").max()
    gain = min(10 ** ((loudness + 6) / 20) / np.sqrt(power), 10 ** (peak / 20) / np.abs(x).max())
    return x * gain

# --- Alerts to choose from

def petal(): return room(mix((0, .8, -.2, kalimba(hz("A5"))), (.085, 1, .2, kalimba(hz("D6")))))
def dew(): return room(mix((0, 1, -.1, drop(760)), (.11, .55, .3, drop(1180, .6))), .6, .22)
def chime(): return room(mix((0, 1, 0, glass(hz("Gb6"))), (.06, .5, .25, glass(hz("A6")))), .9, .2)
def lark():
    def call(a, b, n, wobble):
        t = seconds(n); u = t / n; f = a + (b - a) * u + wobble * np.sin(2 * np.pi * 34 * t)
        return np.sin(2 * np.pi * np.cumsum(f) / RATE + .25 * np.sin(4 * np.pi * np.cumsum(f) / RATE)) * np.sin(np.pi * u) ** .7
    return room(mix((0, .7, -.2, call(2500, 3300, .07, 0)), (.09, 1, 0, call(3500, 2750, .12, 150)), (.24, .6, .2, call(2900, 3600, .06, 0))), .7, .2, 7000)
def pebble(): return room(mix((0, 1, -.15, wood(520)), (.075, .6, .15, wood(690))), .35, .14)
def hum(): return room(mix((0, 1, 0, pad(hz("D4"), .5, .05, .4)), (0, .6, .2, pad(hz("A4"), .5, .08, .4, seed=4)), (0, .3, 0, kalimba(hz("D5"), .6))), .5, .12)
def tower(): return room(mix((0, 1, 0, bell(hz("D5")))), 1.2, .2)
def marble():
    parts, at, gap, strength = [], 0, .15, 1
    while gap > .02: parts.append((at, strength, .1 * len(parts) - .3, struck(1480, [(1, 1, .02), (2.3, .5, .012), (4.1, .2, .006)], .12, 1, .0004))); at += gap; gap *= .72; strength *= .72
    return room(mix(*parts), .4, .16)
ALERTS = {"Petal": petal, "Chime": chime, "Dew": dew, "Hum": hum, "Lark": lark, "Marble": marble, "Pebble": pebble, "Tower": tower}

# --- What happens on the computer

def tune(*notes, step=.11, play=kalimba, wet=.18):
    return room(mix(*[(k * step, .8 + .2 * k / len(notes), -.25 + .5 * k / max(1, len(notes) - 1), play(hz(n))) for k, n in enumerate(notes)]), .7, wet)
def startup():
    chord = [("D3", .9), ("A3", .7), ("D4", .6), ("Gb4", .5), ("A4", .38), ("E5", .26)]
    parts = [(.015 * k, s, (-1) ** k * .4 * k / 5, pad(hz(n), 3.4, .16 + .05 * k, 2.6, 6, k + 10)) for k, (n, s) in enumerate(chord)]
    parts += [(.10 + .13 * k, .30, -.3 + .2 * k, glass(hz(n), 2.6)) for k, n in enumerate(("D5", "A5", "E6", "Gb6"))]
    return room(mix(*parts), 1.8, .34)
def goodbye(): return room(mix(*[(.12 * k, .34, .3 - .2 * k, glass(hz(n), 2.2)) for k, n in enumerate(("Gb6", "E6", "A5", "D5"))], (.3, .5, 0, pad(hz("D4"), 1.6, .2, 1.3))), 1.2, .28)
def crumple(): return room(paper(.75, 900, 5, lambda t: .25 + .75 * np.sin(np.pi * min(1, t * 1.25)) ** 2) + np.pad(paper(.22, 260, 6, lambda t: 1 - t), ((0, 0), (int(.5 * RATE), int(.03 * RATE)))), .4, .12)
def into_trash():
    t = seconds(.28); thud = np.sin(2 * np.pi * np.cumsum(150 * np.exp(-t / .09) + 70) / RATE) * np.exp(-t / .05) * fade(t, .002)
    return room(paper(.30, 190, 8, lambda t: (1 - t) ** 1.5) * .9 + np.pad(mix((.03, .55, 0, thud)), ((0, 0), (0, 10 ** 6)))[:, :int(.30 * RATE)], .3, .12)
def puff():
    t = seconds(.34); air = np.random.default_rng(12).normal(0, 1, t.size); out = sum(band(air, f, f * 2.4) * np.exp(-((t - .03 - k * .045) / .045) ** 2) for k, f in enumerate((1500, 850, 450)))
    return room(mix((0, 1, 0, out)), .3, .1)
def shutter():
    def click(f, last, seed): t = seconds(.06); return band(np.random.default_rng(seed).normal(0, 1, t.size), f, f * 3.2) * np.exp(-t / last) * fade(t, .0004)
    return room(mix((0, 1, -.1, click(1900, .006, 20)), (.016, .5, .1, click(900, .012, 21)), (.085, .85, .1, click(1500, .008, 22)), (.098, .5, -.1, click(700, .014, 23))), .25, .10, 8000)
def tick(): return room(mix((0, 1, 0, struck(hz("D6"), [(1, 1, .030), (2.76, .25, .012)], .16, 1, .001))), .2, .08)
def warning(): return room(mix((0, 1, -.1, kalimba(hz("E5"))), (.13, 1, .1, kalimba(hz("Bb4")))), .6, .16)
def failure(): return room(mix((0, 1, -.1, kalimba(hz("D5"), bright=.9)), (.14, 1, .1, kalimba(hz("Ab4"), bright=.9)), (.14, .4, 0, pad(hz("D3"), .5, .04, .4))), .6, .14)
def ringing(*notes, rounds, step, pause, play=bell):
    parts = [(r * pause + k * step, 1, -.2 + .1 * k, play(hz(n), 1.6)) for r in range(rounds) for k, n in enumerate(notes)]
    return room(mix(*parts), .9, .18)

# Names as in the freedesktop sound naming specification.
EVENTS = {
    "bell bell-window-system bell-terminal dialog-information window-attention": petal, "dialog-warning": warning, "dialog-error suspend-error software-update-urgent": failure, "dialog-question window-question": lambda: tune("D5", "G5"),
    "complete complete-download complete-copy": lambda: tune("D5", "Gb5", "A5", step=.085), "message message-new-email": lambda: tune("A5", "D6", "E6", step=.07, play=glass), "message-new-instant": lambda: tune("E6", "A6", step=.06),
    "message-sent-instant message-sent-email": lambda: tune("A5", "E6", step=.05), "device-added power-plug": lambda: tune("D5", "A5", step=.09), "device-removed power-unplug": lambda: tune("A5", "D5", step=.09),
    "network-connectivity-established": lambda: tune("G5", "D6", step=.08), "network-connectivity-lost": lambda: tune("D6", "G5", step=.08), "battery-caution battery-low": lambda: tune("Gb5", "D5", "B4", step=.15),
    "trash-empty": crumple, "file-trash": into_trash, "item-deleted": puff, "screen-capture camera-shutter": shutter, "audio-volume-change": tick,
    "desktop-login service-login": startup, "desktop-logout service-logout": goodbye,
    "alarm-clock-elapsed": lambda: ringing("D5", "A5", "Gb5", "A5", rounds=3, step=.17, pause=1.15, play=glass), "phone-incoming-call": lambda: ringing("D5", "E5", "A5", "E5", "Gb5", rounds=2, step=.2, pause=1.7, play=kalimba),
}
QUIET = {"audio-volume-change": -27, "file-trash": -27, "trash-empty": -25, "item-deleted": -27, "screen-capture": -25, "desktop-login": -21, "desktop-logout": -24}

def write(file, sound):
    data = io.BytesIO()
    noise = np.random.default_rng(0).triangular(-1, 0, 1, sound.shape)
    with wave.open(data, "wb") as w:
        w.setnchannels(2); w.setsampwidth(2); w.setframerate(RATE); w.writeframes((np.clip(sound, -1, 1) * 32766 + noise).round().astype("<i2").T.tobytes())
    subprocess.run(["oggenc", "-Q", "-q", "6", "-s", "1", "-o", file, "-"], input=data.getvalue(), check=True)

def main(to):
    os.makedirs(f"{to}/stereo", exist_ok=True); os.makedirs(f"{to}/alerts", exist_ok=True)
    for names, make in EVENTS.items():
        first, *others = names.split(); write(f"{to}/stereo/{first}.oga", finish(make(), QUIET.get(first, -23)))
        for name in others:
            if os.path.lexists(f"{to}/stereo/{name}.oga"): os.remove(f"{to}/stereo/{name}.oga")
            os.symlink(f"{first}.oga", f"{to}/stereo/{name}.oga")
    for name, make in ALERTS.items(): write(f"{to}/alerts/{name}.oga", finish(make()))
    with open(f"{to}/index.theme", "w") as f:
        f.write("[Sound Theme]\nName=Larkspur\nComment=The sounds of Larkspur\nInherits=freedesktop\nExample=bell\nDirectories=stereo\n\n[stereo]\nOutputProfile=stereo\n")

if __name__ == "__main__": main(sys.argv[1])

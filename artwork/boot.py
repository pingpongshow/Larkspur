#!/usr/bin/env python3
"""Draws what is on the screen while the computer starts: boot.py DIRECTORY LARKSPUR-WALLPAPER.jpg

The question for the disk's password looks like the lock screen, so that nothing
jumps when the desktop follows. Texts are pictures, as there are no fonts yet.
"""
import io, math, os, subprocess, sys
from PIL import Image, ImageEnhance

def draw(name, w, h, body, scales=(1, 2)):
    for s in scales:
        text = f'<svg xmlns="http://www.w3.org/2000/svg" width="{w * s}" height="{h * s}" viewBox="0 0 {w} {h}">{body}</svg>'
        png = subprocess.run(["rsvg-convert"], input=text.encode(), stdout=subprocess.PIPE, check=True).stdout
        Image.open(io.BytesIO(png)).convert("RGBA").save(f"{to}/{name}{'@2' if s == 2 else ''}.png", optimize=True)

# The flower of the menu bar: five petals around an open middle, and a spur.
PETAL = "M0 -2.4C-3.6 -4.6 -3.9 -9 0 -11.2C3.9 -9 3.6 -4.6 0 -2.4Z"
def flower(x, y, s, fill="#fff"):
    return f'<g transform="translate({x} {y}) scale({s})">' + "".join(f'<path transform="rotate({k * 72})" d="{PETAL}" fill="{fill}"/>' for k in range(5)) + '</g>'
def label(text, w, h, size, weight=600, opacity=1):
    return (f'<defs><filter id="s" x="-20%" y="-60%" width="140%" height="240%"><feGaussianBlur stdDeviation="1.6"/></filter></defs>'
            + "".join(f'<text x="{w / 2}" y="{h / 2 + size * .36 + dy}" font-family="Inter" font-size="{size}" font-weight="{weight}" text-anchor="middle" fill="{c}" fill-opacity="{a}"{f}>{text}</text>'
                      for dy, c, a, f in ((1, "#000", .35, ' filter="url(#s)"'), (0, "#fff", opacity, ""))))

def main(folder, wallpaper):
    global to
    to = folder; os.makedirs(to, exist_ok=True)
    picture = Image.open(wallpaper).convert("RGB")
    # As dark as behind the lock screen. Plymouth only reads PNG, so a size that is enough for the first seconds.
    picture = ImageEnhance.Brightness(picture.resize((1920, 1200), Image.LANCZOS)).enhance(.85)
    picture.save(f"{to}/background.png", optimize=True)
    draw("logo", 96, 96, flower(48, 49, 4))
    draw("badge", 80, 80, '<circle cx="40" cy="40" r="35.5" fill="#6c5bd0"/><circle cx="40" cy="40" r="35.5" fill="none" stroke="#fff" stroke-opacity=".45"/>' + flower(40, 40.8, 2.1))
    draw("field", 240, 40, '<rect x="5.5" y="4.5" width="229" height="31" rx="15.5" fill="#1a1433" fill-opacity=".34" stroke="#fff" stroke-opacity=".5"/>')
    draw("bullet", 10, 10, '<circle cx="5" cy="5" r="3.6" fill="#fff"/>')
    draw("caps", 18, 18, '<path d="M9 2.5L15 9H11.8V12H6.2V9H3ZM6.2 13.6H11.8V15.4H6.2Z" fill="#fff" fill-opacity=".85"/>')
    draw("title", 420, 28, label("Unlock Larkspur", 420, 28, 16.5))
    draw("hint", 240, 40, '<text x="15" y="24.8" font-family="Inter" font-size="13.5" fill="#fff" fill-opacity=".62">Enter Password</text>')
    # One for each word that larkspur-unlock asks with.
    for name, text in {"wrong": "That password is not right. Try again, or type the recovery key.",
                       "wrong-key": "That is not the recovery key of this disk.",
                       "locked": "Too many tries. Type the recovery key, or turn the computer off and wait a while.",
                       "no-chip": "The security chip does not open this disk any more. Type the recovery key."}.items():
        draw("say-" + name, 620, 24, label(text, 620, 24, 12, 500, .92))
    for n in range(12):
        dots = "".join(f'<rect x="-1.15" y="-11" width="2.3" height="6" rx="1.15" transform="rotate({k * 30})" fill="#fff" fill-opacity="{max(.16, 1 - ((n - k) % 12) * .085):.3f}"/>' for k in range(12))
        draw(f"wait-{n}", 28, 28, f'<g transform="translate(14 14)">{dots}</g>')

if __name__ == "__main__": main(*sys.argv[1:])

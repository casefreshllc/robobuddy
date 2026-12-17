"""Draws Robobuddy's app icon: a flat white robot on a plain black tile.
Writes Resources/AppIcon.iconset (every size macOS needs) and Resources/icon-1024.png.
    pip install cairocffi && python3 tools/make_icon.py
"""
import math, os, sys
import cairocffi as cairo

def rrect(c, x, y, w, h, r):
    c.new_sub_path()
    c.arc(x + w - r, y + r, r, -math.pi / 2, 0)
    c.arc(x + w - r, y + h - r, r, 0, math.pi / 2)
    c.arc(x + r, y + h - r, r, math.pi / 2, math.pi)
    c.arc(x + r, y + r, r, math.pi, 3 * math.pi / 2)
    c.close_path()

def draw(size):
    s = cairo.ImageSurface(cairo.FORMAT_ARGB32, size, size)
    c = cairo.Context(s)
    c.scale(size / 1024, size / 1024)
    # Black tile on the macOS icon grid, with a soft shadow
    tx, ty, tw, r = 100, 92, 824, 186
    for i in range(14):
        c.set_source_rgba(0, 0, 0, 0.018)
        rrect(c, tx - i + 2, ty - i + 14, tw + 2 * i - 4, tw + 2 * i - 4, r + i); c.fill()
    rrect(c, tx, ty, tw, tw, r); c.set_source_rgb(0, 0, 0); c.fill()

    W = (1, 1, 1)
    cx = 512
    c.set_source_rgb(*W)
    # Antenna
    rrect(c, cx - 14, 258, 28, 80, 14); c.fill()
    c.arc(cx, 248, 38, 0, 2 * math.pi); c.fill()
    # Ears
    rrect(c, 240, 490, 56, 140, 26); c.fill()
    rrect(c, 728, 490, 56, 140, 26); c.fill()
    # Head with the face cut out (even-odd)
    c.set_fill_rule(cairo.FILL_RULE_EVEN_ODD)
    rrect(c, 282, 330, 460, 420, 120)
    rrect(c, cx - 116, 470, 64, 104, 32)   # left eye
    rrect(c, cx + 52, 470, 64, 104, 32)    # right eye
    c.fill()
    # Smile (black stroke on the white head)
    c.set_source_rgb(0, 0, 0)
    c.set_line_width(26); c.set_line_cap(cairo.LINE_CAP_ROUND)
    c.arc(cx, 600, 62, math.radians(25), math.radians(155)); c.stroke()
    return s

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
out = os.path.join(ROOT, "Resources", "AppIcon.iconset")
os.makedirs(out, exist_ok=True)
for base in (16, 32, 128, 256, 512):
    for scale in (1, 2):
        px = base * scale
        draw(px).write_to_png(os.path.join(out, f"icon_{base}x{base}" + ("@2x" if scale == 2 else "") + ".png"))
draw(1024).write_to_png(os.path.join(ROOT, "Resources", "icon-1024.png"))
print("icons written")

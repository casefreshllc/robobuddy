"""Draws Robobuddy's app icon: an original little robot mascot on a dark rounded tile.
Writes Resources/AppIcon.iconset (every size macOS needs) and Resources/icon-1024.png.
    pip install cairocffi && python3 tools/make_icon.py
"""
import math, os, sys
import cairocffi as cairo

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")

def rrect(c, x, y, w, h, r):
    c.new_sub_path()
    c.arc(x + w - r, y + r, r, -math.pi / 2, 0)
    c.arc(x + w - r, y + h - r, r, 0, math.pi / 2)
    c.arc(x + r, y + h - r, r, math.pi / 2, math.pi)
    c.arc(x + r, y + r, r, math.pi, 3 * math.pi / 2)
    c.close_path()

def hexcol(h, a=1.0):
    h = h.lstrip("#")
    return (int(h[0:2], 16) / 255, int(h[2:4], 16) / 255, int(h[4:6], 16) / 255, a)

def draw(size):
    s = cairo.ImageSurface(cairo.FORMAT_ARGB32, size, size)
    c = cairo.Context(s)
    c.scale(size / 1024, size / 1024)

    # Tile (macOS icon grid: 824 px tile with a soft shadow)
    tx, ty, tw, r = 100, 92, 824, 186
    for i in range(14):
        c.set_source_rgba(0, 0, 0, 0.018)
        rrect(c, tx - i + 2, ty - i + 14, tw + 2 * i - 4, tw + 2 * i - 4, r + i)
        c.fill()
    g = cairo.LinearGradient(0, ty, 0, ty + tw)
    g.add_color_stop_rgba(0, *hexcol("#34343a"))
    g.add_color_stop_rgba(1, *hexcol("#17171b"))
    rrect(c, tx, ty, tw, tw, r)
    c.set_source(g)
    c.fill_preserve()
    c.set_source_rgba(1, 1, 1, 0.07)
    c.set_line_width(3)
    c.stroke()

    cx = 512
    coral, coral_dark = hexcol("#ff7a52"), hexcol("#e0553a")
    # Antenna
    c.set_source_rgba(*hexcol("#c9ccd6"))
    rrect(c, cx - 13, 236, 26, 92, 13); c.fill()
    glow = cairo.RadialGradient(cx, 222, 6, cx, 222, 80)
    glow.add_color_stop_rgba(0, *hexcol("#ffd34d", 0.55))
    glow.add_color_stop_rgba(1, *hexcol("#ffd34d", 0.0))
    c.set_source(glow); c.arc(cx, 222, 80, 0, 2 * math.pi); c.fill()
    c.set_source_rgba(*hexcol("#ffcf3f")); c.arc(cx, 222, 40, 0, 2 * math.pi); c.fill()
    c.set_source_rgba(1, 1, 1, 0.55); c.arc(cx - 12, 208, 12, 0, 2 * math.pi); c.fill()

    # Ears (bolts on the sides)
    for x in (226, 738):
        c.set_source_rgba(*coral_dark)
        rrect(c, x, 470, 60, 150, 26); c.fill()
        c.set_source_rgba(*hexcol("#c9ccd6"))
        c.arc(x + 30, 545, 14, 0, 2 * math.pi); c.fill()

    # Head
    hx, hy, hw, hh = 268, 318, 488, 440
    hg = cairo.LinearGradient(0, hy, 0, hy + hh)
    hg.add_color_stop_rgba(0, *hexcol("#ff9468"))
    hg.add_color_stop_rgba(1, *coral_dark)
    rrect(c, hx, hy, hw, hh, 120); c.set_source(hg); c.fill()
    # top shine
    c.set_source_rgba(1, 1, 1, 0.16)
    rrect(c, hx + 60, hy + 22, hw - 120, 40, 20); c.fill()

    # Face screen
    sx, sy, sw, sh = 320, 400, 384, 270
    c.set_source_rgba(*hexcol("#1b2230"))
    rrect(c, sx, sy, sw, sh, 84); c.fill()
    c.set_source_rgba(1, 1, 1, 0.06)
    rrect(c, sx + 18, sy + 14, sw - 36, 60, 30); c.fill()

    # Eyes (cyan, with a soft glow and a highlight)
    cyan = hexcol("#5fe3ec")
    for ex in (cx - 82, cx + 82):
        eg = cairo.RadialGradient(ex, 520, 10, ex, 520, 90)
        eg.add_color_stop_rgba(0, *hexcol("#5fe3ec", 0.35))
        eg.add_color_stop_rgba(1, *hexcol("#5fe3ec", 0.0))
        c.set_source(eg); c.arc(ex, 520, 90, 0, 2 * math.pi); c.fill()
        c.set_source_rgba(*cyan)
        rrect(c, ex - 30, 472, 60, 92, 30); c.fill()
        c.set_source_rgba(1, 1, 1, 0.85)
        c.arc(ex + 8, 496, 11, 0, 2 * math.pi); c.fill()

    # Smile
    c.set_source_rgba(*cyan)
    c.set_line_width(18)
    c.set_line_cap(cairo.LINE_CAP_ROUND)
    c.arc(cx, 586, 52, math.radians(25), math.radians(155))
    c.stroke()

    # Cheeks
    c.set_source_rgba(*hexcol("#ff6f91", 0.55))
    for x in (cx - 140, cx + 140):
        c.save(); c.translate(x, 612); c.scale(1.4, 1); c.arc(0, 0, 18, 0, 2 * math.pi); c.restore(); c.fill()

    # Neck / chin plate
    c.set_source_rgba(*hexcol("#c9ccd6"))
    rrect(c, cx - 110, 770, 220, 44, 22); c.fill()
    c.set_source_rgba(*hexcol("#9ea2ae"))
    for i in range(-2, 3):
        c.arc(cx + i * 40, 792, 7, 0, 2 * math.pi); c.fill()
    return s

out = os.path.join(ROOT, "Resources", "AppIcon.iconset")
os.makedirs(out, exist_ok=True)
for base in (16, 32, 128, 256, 512):
    for scale in (1, 2):
        px = base * scale
        name = f"icon_{base}x{base}" + ("@2x" if scale == 2 else "") + ".png"
        draw(px).write_to_png(os.path.join(out, name))
draw(1024).write_to_png(os.path.join(ROOT, "Resources", "icon-1024.png"))
print("icons written")

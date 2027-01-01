# Draws assets/AppIcon-1024.png, the app icon: a viewfinder, a dial and the red record light,
# in the same black, white and ice blue as the app itself. There are no words in it, so it
# stays the same when the app gets another name.
# Design source only: the app does not need it. Run from the project folder with
# Python 3, Pillow and numpy:  python3 design/icon/draw-app-icon.py
import numpy as np
from PIL import Image, ImageFilter

N, UP = 1024, 3                       # drawn three times too large, then made smaller, for clean edges
S = N * UP
y, x = np.mgrid[0:S, 0:S].astype(np.float32)
x, y = (x + 0.5) / UP, (y + 0.5) / UP
WHITE, ICE, RED = (240, 240, 250), (125, 199, 255), (255, 75, 68)


def cover(d):
    """How much of each point is inside a shape, from its distance to the edge."""
    return np.clip(0.5 - d * UP, 0, 1)


def body(inset):
    """The rounded square of a Mac icon: 824 wide in the middle, with Apple's soft corners."""
    half, r = 412 - inset, 185 * 1.18 - inset
    px, py = np.abs(x - 512) - (half - r), np.abs(y - 512) - (half - r)
    mx, my = np.maximum(px, 0), np.maximum(py, 0)
    n = 2.55
    return (mx ** n + my ** n) ** (1 / n) + np.minimum(np.maximum(px, py), 0) - r


def paint(img, colour, a):
    a = a[..., None]
    img[..., :3] = img[..., :3] * (1 - a) + np.array(colour, np.float32) * a


def box(x0, y0, x1, y1):
    return np.maximum(np.maximum(x0 - x, x - x1), np.maximum(y0 - y, y - y1))


img = np.zeros((S, S, 4), np.float32)
t = np.clip((y - 100) / 824, 0, 1)[..., None]
top, mid, low = (np.array(c, np.float32) for c in ((30, 36, 46), (11, 14, 19), (4, 5, 7)))
img[..., :3] = np.where(t < 0.55, top + (mid - top) * t / 0.55, mid + (low - mid) * (t - 0.55) / 0.45)
glow = np.clip(1 - np.hypot((x - 512) / 620, (y - 30) / 430), 0, 1) ** 1.6
paint(img, ICE, glow * 0.20)

# The thin edge that catches the light at the top.
edge = cover(body(0)) - cover(body(5))
paint(img, (255, 255, 255), edge * (0.05 + 0.33 * np.clip(1 - (y - 100) / 300, 0, 1)))

# The four corners of a viewfinder.
a, b, arm, w = 256, 768, 132, 34
marks = np.zeros((S, S), np.float32)
for cx, dx in ((a, 1), (b, -1)):
    for cy, dy in ((a, 1), (b, -1)):
        xs, ys = sorted((cx, cx + dx * arm)), sorted((cy, cy + dy * w))
        marks = np.maximum(marks, cover(box(xs[0], ys[0], xs[1], ys[1])))
        xs, ys = sorted((cx, cx + dx * w)), sorted((cy, cy + dy * arm))
        marks = np.maximum(marks, cover(box(xs[0], ys[0], xs[1], ys[1])))
paint(img, WHITE, marks)

# The dial: a dim ring, and an ice blue arc that runs two thirds of the way round.
far, R, half = np.hypot(x - 512, y - 512), 160, 14
ring = np.abs(far - R) - half
paint(img, WHITE, cover(ring) * 0.17)
turn = (np.degrees(np.arctan2(x - 512, 512 - y)) + 360) % 360      # 0 at the top, clockwise
END = 240
arc = np.where(turn <= END, ring, 1e3)
for deg in (0, END):
    ex, ey = 512 + R * np.sin(np.radians(deg)), 512 - R * np.cos(np.radians(deg))
    arc = np.minimum(arc, np.hypot(x - ex, y - ey) - half)
paint(img, ICE, cover(arc))

# The record light, with a little glow around it.
paint(img, RED, np.exp(-np.maximum(far - 78, 0) / 26) * 0.22 * (far >= 78))
paint(img, RED, cover(far - 78))

img[..., 3] = cover(body(0)) * 255
icon = Image.fromarray(np.clip(img + 0.5, 0, 255).astype(np.uint8), "RGBA").resize((N, N), Image.LANCZOS)

shadow = Image.new("RGBA", (N, N), (0, 0, 0, 0))
shadow.putalpha(icon.getchannel("A").point(lambda v: v * 92 // 255).transform(
    (N, N), Image.AFFINE, (1, 0, 0, 0, 1, -12)).filter(ImageFilter.GaussianBlur(14)))
shadow.alpha_composite(icon)
shadow.save("assets/AppIcon-1024.png", optimize=True)

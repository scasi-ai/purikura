#!/usr/bin/env python3
"""Pirikura original sticker art: the source for ios/PirikuraApp/Purikura/StickerArtData.swift.

Every sticker is drawn on a 100 x 100 canvas as a list of ops. An op is one string:

    "<fill> <stroke> <width>|<path>"        e.g. "#F4E8CC #2A2119 2.6|M 20 60 Q 50 10 80 60 Z"
    "@<fill> <stroke> <width>|<path>"       the same, painted only where art already is (source-atop)

Tones are #RRGGBB, #RRGGBBAA, "-" (none), or theme tones: pop, pop2, popL, pop2L (L = mixed with white for pastel).
Paths: absolute SVG subset M L Q C Z, plus "O cx cy rx ry" for an ellipse. Strokes are round-capped, round-joined.

Run:  python3 design/sticker-art/stickerart.py            # writes the Swift data file
      python3 design/sticker-art/stickerart.py --preview DIR  # also renders PNG contact sheets with PIL
"""
import math
import os
import random
import re
import sys

# ---------------------------------------------------------------------------------------------------------------
# Builders

def f(v):
    s = f"{v:.1f}"
    return s[:-2] if s.endswith(".0") else s


def P(*parts):
    out = []
    for p in parts:
        out.append(p if isinstance(p, str) else f(p))
    return " ".join(out)


def ell(cx, cy, rx, ry=None):
    return P("O", cx, cy, rx, ry if ry is not None else rx)


def star(cx, cy, r_out, r_in, n=5, rot=-90, round_=0.0):
    pts = []
    for k in range(n * 2):
        r = r_out if k % 2 == 0 else r_in
        a = math.radians(rot + k * 180 / n)
        pts.append((cx + r * math.cos(a), cy + r * math.sin(a)))
    if round_ <= 0:
        return "M " + " L ".join(f"{f(x)} {f(y)}" for x, y in pts) + " Z"
    # rounded star: quad curves through midpoints, corners as controls
    m = lambda a, b: ((a[0] + b[0]) / 2, (a[1] + b[1]) / 2)
    d = []
    n2 = len(pts)
    start = m(pts[-1], pts[0])
    d.append(P("M", *start))
    for k in range(n2):
        c = pts[k]
        e = m(pts[k], pts[(k + 1) % n2])
        d.append(P("Q", c[0], c[1], e[0], e[1]))
    return " ".join(d) + " Z"


def heart(cx, cy, w, tilt=0.0):
    """Heart centred near (cx, cy), w wide."""
    s = w / 2
    pts = [
        ("M", (0, -0.45)),
        ("C", (-0.15, -1.0), (-1.05, -0.95), (-1.0, -0.25)),
        ("C", (-0.95, 0.25), (-0.4, 0.55), (0, 0.95)),
        ("C", (0.4, 0.55), (0.95, 0.25), (1.0, -0.25)),
        ("C", (1.05, -0.95), (0.15, -1.0), (0, -0.45)),
    ]
    ca, sa = math.cos(tilt), math.sin(tilt)
    def tr(p):
        x, y = p[0] * s, p[1] * s
        return (cx + x * ca - y * sa, cy + x * sa + y * ca)
    d = []
    for cmd, *ps in pts:
        d.append(cmd + " " + " ".join(f"{f(tr(p)[0])} {f(tr(p)[1])}" for p in ps))
    return " ".join(d) + " Z"


def sparkle(cx, cy, r, thin=0.28):
    """Four-point sparkle."""
    t = r * thin
    return P("M", cx, cy - r, "Q", cx + t * 0.4, cy - t * 0.4, cx + r, cy,
             "Q", cx + t * 0.4, cy + t * 0.4, cx, cy + r,
             "Q", cx - t * 0.4, cy + t * 0.4, cx - r, cy,
             "Q", cx - t * 0.4, cy - t * 0.4, cx, cy - r, "Z")


class Art:
    def __init__(self, key, pack, title_en, title_ja, title_ko, about):
        self.key, self.pack = key, pack
        self.titles = (title_en, title_ja, title_ko)
        self.about = about
        self.ops = []
        self.tag = None
        self.motion = {"vintage": "hose", "kawaii": "squish", "budgies": "bob"}.get(pack, "bounce")

    def op(self, fill, stroke, width, d, atop=False):
        tag = "{" + self.tag + "}" if self.tag else ""
        self.ops.append(tag + ("@" if atop else "") + f"{fill} {stroke} {f(width)}|{d}")
        return self

    def fill(self, tone, d):
        return self.op(tone, "-", 0, d)

    def line(self, tone, width, d):
        return self.op("-", tone, width, d)

    def shape(self, fill, stroke, width, d):
        return self.op(fill, stroke, width, d)


ART = []


class tagged:
    """Ops drawn inside `with tagged(a, "blink"):` belong to an animation layer. "x" is drawn only while x is on,
    "!x" only while it is off, and "fx" is a floating overlay (notes, Zzz, sparkles) that drifts up on its own.
    Still pictures (thumbnails, placing, exports) draw with nothing on, plus fx."""
    def __init__(self, a, tag):
        self.a, self.t = a, tag

    def __enter__(self):
        self.prev = self.a.tag
        self.a.tag = self.t

    def __exit__(self, *exc):
        self.a.tag = self.prev


def art(*a):
    x = Art(*a)
    ART.append(x)
    return x

# ---------------------------------------------------------------------------------------------------------------
# Vintage "rubber hose" pack: Pino and friends. Sepia ink on aged paper, noodle limbs, solid ball hands, oval eyes
# (never pie-cut), round shoes.

INK = "#2A2119"
PAPER = "#F4E8CC"
SHADE = "#DCC79C"
RED = "#B4523A"
INK_W = 2.6


def v_eye(a, cx, cy, w=6.5, h=9, look=(0.8, 1.6), lid=False):
    a.shape(PAPER, INK, 1.8, ell(cx, cy, w / 2, h / 2))
    # Friendly by rule (sticker audit): big pupils looking straight out, two shines, never half-lidded or sideways.
    px, py = cx, cy + min(1.0, max(0.0, look[1]) * 0.4)
    a.fill(INK, ell(px, py, w * 0.36, h * 0.38))
    a.fill(PAPER, ell(px - w * 0.1, py - h * 0.14, w * 0.12, w * 0.12))
    a.fill(PAPER, ell(px + w * 0.12, py + h * 0.14, w * 0.05, w * 0.05))
    with tagged(a, "blink"):
        a.shape(PAPER, INK, 1.8, ell(cx, cy, w / 2, h / 2))
        a.line(INK, 1.8, P("M", cx - w / 2, cy + h * 0.1, "Q", cx, cy + h * 0.42, cx + w / 2, cy + h * 0.1))


def v_blush(a, *pts):
    for (x, y) in pts:
        a.op(RED + "60", "-", 0, ell(x, y, 4.4, 2.8))


def v_brows(a, x1, x2, y, lift=2):
    for x in (x1, x2):
        a.line(INK, 1.6, P("M", x - 3, y + 0.6, "Q", x, y - lift, x + 3, y + 0.6))


def v_grin(a, cx, cy, w=12, h=7, tongue=True):
    d = P("M", cx - w / 2, cy, "Q", cx, cy + 1.2, cx + w / 2, cy, "Q", cx + w * 0.3, cy + h, cx, cy + h,
          "Q", cx - w * 0.3, cy + h, cx - w / 2, cy, "Z")
    a.shape(INK, INK, 1.4, d)
    if tongue:
        a.fill(RED, ell(cx, cy + h * 0.72, w * 0.22, h * 0.22))
    # cheek dimples
    a.line(INK, 1.4, P("M", cx - w / 2 - 1.4, cy - 1.4, "Q", cx - w / 2 - 0.6, cy + 0.2, cx - w / 2 - 1.2, cy + 1.6))
    a.line(INK, 1.4, P("M", cx + w / 2 + 1.4, cy - 1.4, "Q", cx + w / 2 + 0.6, cy + 0.2, cx + w / 2 + 1.2, cy + 1.6))


def v_smile(a, cx, cy, w=8):
    a.line(INK, 1.8, P("M", cx - w / 2, cy, "Q", cx, cy + w * 0.55, cx + w / 2, cy))


def hose(a, x1, y1, cx, cy, x2, y2, w=3.4):
    a.line(INK, w, P("M", x1, y1, "Q", cx, cy, x2, y2))


def ball_hand(a, x, y, r=3.6, thumb=(-1, -1)):
    a.fill(INK, ell(x, y, r, r))
    a.fill(INK, ell(x + thumb[0] * r * 0.85, y + thumb[1] * r * 0.85, r * 0.42, r * 0.42))
    a.fill(PAPER, ell(x - r * 0.35, y - r * 0.4, r * 0.22, r * 0.18))


def wave_hand(a, x, y, r=3.8, angle=-60):
    """Open hand: palm with three short fingers fanned toward angle (degrees)."""
    a.fill(INK, ell(x, y, r, r))
    for k in (-35, 0, 35):
        t = math.radians(angle + k)
        a.line(INK, 2.2, P("M", x, y, "L", x + math.cos(t) * r * 1.75, y + math.sin(t) * r * 1.75))
    a.fill(PAPER, ell(x - r * 0.3, y - r * 0.2, r * 0.22, r * 0.18))


def peace_hand(a, x, y, r=3.6, angle=-90):
    a.fill(INK, ell(x, y, r, r))
    for k in (-16, 16):
        t = math.radians(angle + k)
        a.line(INK, 2.4, P("M", x, y, "L", x + math.cos(t) * r * 2.3, y + math.sin(t) * r * 2.3))


def shoe(a, x, y, flip=1, w=8.5, h=4.6):
    a.shape(INK, INK, 1, ell(x + flip * w * 0.18, y, w / 2, h / 2))
    a.fill(PAPER, ell(x + flip * w * 0.32, y - h * 0.2, w * 0.13, h * 0.13))


def aged(a, seed):
    """Paper wear: ink specks and pale scuffs, only on top of the art."""
    rnd = random.Random(seed)
    for _ in range(26):
        x, y = rnd.uniform(6, 94), rnd.uniform(6, 94)
        r = rnd.uniform(0.25, 0.7)
        a.op(INK + "40", "-", 0, ell(x, y, r, r * rnd.uniform(0.6, 1.0)), atop=True)
    for _ in range(7):
        x, y = rnd.uniform(10, 90), rnd.uniform(10, 90)
        a.op(PAPER + "38", "-", 0, ell(x, y, rnd.uniform(1.2, 2.6), rnd.uniform(0.6, 1.4)), atop=True)
    a.op(SHADE + "30", "-", 0, P("M 0 72 L 100 62 L 100 100 L 0 100 Z"), atop=True)


def v_pino(a, peace=False):
    """Pino, the lutino budgie, as a 1930s rubber-hose cartoon: egg body, forelock curl, hooked beak, noodle limbs."""
    body = P("M 22 58 C 22 32 34 16 50 16 C 66 16 78 32 78 58 C 78 80 66 88 50 88 C 34 88 22 80 22 58 Z")
    a.shape(SHADE, INK, 2.2, P("M 44 82 L 42 97 Q 50 100 58 97 L 56 82 Z"))
    a.line(INK, 1.4, P("M 50 86 L 50 96"))
    if peace:
        hose(a, 40, 84, 38, 90, 33, 93)
        hose(a, 60, 84, 68, 86, 76, 82)
        shoe(a, 31, 94, -1)
        shoe(a, 78, 82, 1)
        hose(a, 26, 52, 8, 42, 14, 24)
        peace_hand(a, 14, 23, angle=-100)
        hose(a, 74, 60, 86, 66, 82, 74)
        ball_hand(a, 82, 75, thumb=(-1, -0.6))
    else:
        hose(a, 40, 84, 37, 90, 32, 93)
        hose(a, 60, 84, 63, 90, 68, 93)
        shoe(a, 31, 94, -1)
        shoe(a, 69, 94, 1)
        with tagged(a, "!alt"):
            hose(a, 74, 52, 92, 44, 86, 22)
            wave_hand(a, 86, 20, angle=-80)
        with tagged(a, "alt"):
            hose(a, 74, 52, 96, 50, 95, 30)
            wave_hand(a, 95, 28, angle=-45)
        hose(a, 26, 60, 12, 66, 19, 74)
        ball_hand(a, 19, 75, thumb=(1, -0.6))
    a.shape(PAPER, INK, INK_W, body)
    a.fill(SHADE, P("M 22.4 62 Q 50 78 77.6 62 C 76 80 66 88 50 88 C 34 88 24 80 22.4 62 Z"))
    a.line(INK, INK_W, body)
    # folded wings with scallops
    for side in (-1, 1):
        sx = lambda v: 50 + side * (v - 50)
        a.shape(SHADE, INK, 2, P("M", sx(75), 56, "Q", sx(81), 66, sx(77), 78, "Q", sx(72), 82, sx(69), 77, "Q", sx(67), 66, sx(75), 56, "Z"))
        for v in (65, 72):
            a.line(INK, 1.3, P("M", sx(70.6), v, "Q", sx(73.2), v + 2.4, sx(75.8), v))
    # forelock curl and crown feathers
    a.line(INK, 2, P("M 48 17 Q 44 8 51 6 Q 57 6 55 11 Q 53 14 50.6 11.6"))
    if peace:
        v_eye(a, 41, 42, 6.5, 9, look=(-0.6, 1.6))
        a.line(INK, 2.2, P("M 55 43 Q 59 39 63 43"))
    else:
        v_eye(a, 41, 42, 6.5, 9, look=(1, 1.8))
        v_eye(a, 59, 42, 6.5, 9, look=(1, 1.8))
    a.op(RED + "60", "-", 0, ell(31, 54, 5, 3.2))
    a.op(RED + "60", "-", 0, ell(69, 54, 5, 3.2))
    # open beak, a grin of its own
    a.fill(INK, ell(50, 56, 3, 3))
    a.fill(RED, ell(50, 57.4, 1.6, 1.2))
    a.shape(SHADE, INK, 1.6, P("M 45.4 50 Q 50 48.4 54.6 50 Q 53.8 54.6 50 55.6 Q 46.2 54.6 45.4 50 Z"))
    a.shape(SHADE, INK, 1.4, P("M 47 58 Q 50 57.2 53 58 Q 52 61 50 61.4 Q 48 61 47 58 Z"))
    a.shape(PAPER, INK, 1.4, ell(50, 49.2, 4.2, 2.2))


# 1 Pino, vintage, waving
a = art("pinoWave", "vintage", "Pino waves", "ピノのあいさつ", "피노 인사",
        "Pino the budgie as a 1930s cartoon: cream egg body with an inked outline, a forelock curl, hooked beak "
        "open in a grin, one noodle arm waving high, the other on the hip, round shoes.")
v_pino(a)
aged(a, 1)

# 2 Pino, vintage, peace sign and a wink
a = art("pinoPeace", "vintage", "Pino peace", "ピノのピース", "피노 브이",
        "Vintage Pino with a wink and a V sign held up on a long bendy arm, kicking one foot out.")
v_pino(a, peace=True)
aged(a, 2)

# 3 Tabbo the tabby cat, dancing
a = art("cat", "vintage", "Tabbo the cat", "トラ猫タボ", "줄무늬 고양이 타보",
        "A tall pear-shaped striped tabby (cream with ink stripes, not a black cat) dancing on one leg, "
        "a curly spring tail, pointed ears and a striped scarf-free neck; arms thrown up in a jig.")
a.line(INK, 3.2, P("M 70 74 Q 92 76 88 60 Q 85 50 78 56 Q 74 61 80 63"))
hose(a, 44, 80, 40, 88, 42, 94)
hose(a, 56, 80, 66, 82, 72, 74)
shoe(a, 42, 95, 1)
shoe(a, 74, 72, 1, w=7.5)
hose(a, 34, 58, 18, 54, 16, 38)
ball_hand(a, 16, 36, thumb=(1, -0.4))
hose(a, 64, 56, 80, 48, 78, 32)
ball_hand(a, 78, 30, thumb=(-1, -0.4))
cat_body = P("M 34 28 L 30 10 L 42 20 Q 50 18 58 20 L 70 10 L 66 28 Q 72 40 66 50 Q 74 64 66 78 Q 50 88 34 78 Q 26 64 34 50 Q 28 40 34 28 Z")
a.shape(PAPER, INK, INK_W, cat_body)
for d in ("M 45 19 Q 46 23 45 26", "M 50 18.5 L 50 26", "M 55 19 Q 54 23 55 26",
          "M 29 60 Q 34 61 37 64", "M 30 67 Q 35 68 37 71", "M 71 60 Q 66 61 63 64", "M 70 67 Q 65 68 63 71"):
    a.line(INK, 2, d)
a.fill(SHADE, ell(50, 66, 9, 11))
a.fill(INK, P("M 33 14 L 39 21 L 35 24 Z"))
a.fill(INK, P("M 67 14 L 61 21 L 65 24 Z"))
v_eye(a, 43, 34, 7, 10, look=(1.2, 1.2))
v_eye(a, 57, 34, 7, 10, look=(1.2, 1.2))
a.fill(INK, P("M 47.5 41.5 Q 50 40.5 52.5 41.5 L 50 44 Z"))
a.line(INK, 1.6, P("M 50 44 Q 47 48 44 45.5"))
a.line(INK, 1.6, P("M 50 44 Q 53 48 56 45.5"))
for y, dy in ((42, -1.5), (45, 0.5)):
    a.line(INK, 1.1, P("M 40 " + f(y), "L", 28, y + dy * 2))
    a.line(INK, 1.1, P("M 60 " + f(y), "L", 72, y + dy * 2))
v_blush(a, (38, 41), (62, 41))
aged(a, 3)

# 4 Kuma the bear, tipping a boater hat
a = art("bear", "vintage", "Kuma the bear", "くまのクマさん", "곰돌이 쿠마",
        "A barrel-round bear with a big snout and tiny ears set low on the sides, a bow tie in faded red, "
        "tipping a straw boater with one hand and patting his tummy with the other.")
hose(a, 40, 84, 38, 90, 36, 94)
hose(a, 60, 84, 62, 90, 64, 94)
shoe(a, 35, 95, -1, w=10)
shoe(a, 65, 95, 1, w=10)
hose(a, 24, 66, 12, 74, 24, 80, 3.6)
ball_hand(a, 25, 80, thumb=(1, -1))
a.shape(PAPER, INK, INK_W, ell(50, 66, 25, 21))
a.fill(SHADE, ell(50, 72, 14, 11))
a.shape(PAPER, INK, 2.2, ell(29, 34, 5.5, 5))
a.shape(PAPER, INK, 2.2, ell(71, 34, 5.5, 5))
a.fill(SHADE, ell(29, 34, 2.6, 2.4))
a.fill(SHADE, ell(71, 34, 2.6, 2.4))
a.shape(PAPER, INK, INK_W, ell(50, 40, 20, 16))
a.shape(SHADE, INK, 1.8, ell(50, 46, 9, 6.5))
a.fill(INK, ell(50, 42.5, 3.4, 2.4))
a.line(INK, 1.6, P("M 50 45 L 50 48 M 45.5 48 Q 50 51.5 54.5 48"))
v_eye(a, 43, 35, 5.5, 7.5, look=(0.4, 1.2))
v_eye(a, 57, 35, 5.5, 7.5, look=(0.4, 1.2))
a.shape(RED, INK, 1.6, P("M 50 56 L 41 51.5 L 41 60.5 Z M 50 56 L 59 51.5 L 59 60.5 Z"))
a.shape(RED, INK, 1.4, ell(50, 56, 2.4, 2.4))
# boater, lifted
a.shape(SHADE, INK, 2, ell(75, 17, 13, 3.4))
a.shape(PAPER, INK, 2, P("M 66 17 L 67 8 Q 75 5.5 83 8 L 84 17 Z"))
a.fill(RED, P("M 66.6 13 L 83.4 13 L 83.7 16 L 66.3 16 Z"))
hose(a, 74, 60, 92, 46, 84, 22, 3.6)
ball_hand(a, 84, 21, thumb=(-1, 0.5))
v_blush(a, (36, 44), (64, 44))
aged(a, 4)

# 5 Lop the bunny, hopping
a = art("bunny", "vintage", "Lop the bunny", "たれ耳ロップ", "롭 토끼",
        "A plump lop-eared bunny with a happy open grin: both long ears flop down past the cheeks (never upright), "
        "a striped knitted scarf, mid-hop with both feet kicked out.")
hose(a, 42, 82, 36, 86, 30, 84)
hose(a, 58, 82, 64, 86, 70, 86)
shoe(a, 27, 84, -1, w=9, h=5)
shoe(a, 73, 86, 1, w=9, h=5)
a.shape(PAPER, INK, INK_W, P("M 30 62 Q 28 46 50 44 Q 72 46 70 62 Q 72 84 50 84 Q 28 84 30 62 Z"))
a.fill(SHADE, ell(50, 70, 10, 10))
hose(a, 32, 60, 16, 52, 14, 40)
wave_hand(a, 14, 38, angle=-110)
hose(a, 68, 60, 82, 64, 80, 72)
ball_hand(a, 80, 73, thumb=(-1, -0.4))
a.shape(PAPER, INK, INK_W, ell(50, 32, 18, 16))
a.shape(PAPER, INK, INK_W, P("M 38 20 Q 26 16 23 32 Q 20 52 22 64 Q 25 70 29 64 Q 30 46 32 36 Q 34 28 40 26 Z"))
a.shape(PAPER, INK, INK_W, P("M 62 20 Q 74 16 77 32 Q 80 52 78 64 Q 75 70 71 64 Q 70 46 68 36 Q 66 28 60 26 Z"))
a.fill(SHADE, P("M 35 24 Q 28 24 26 36 Q 24 52 25.5 61 Q 27 61 27.5 56 Q 28 44 30 35 Q 32 28 36 27 Z"))
a.fill(SHADE, P("M 65 24 Q 72 24 74 36 Q 76 52 74.5 61 Q 73 61 72.5 56 Q 72 44 70 35 Q 68 28 64 27 Z"))
v_eye(a, 44, 30, 6, 8.5, look=(0.6, 1.6), lid=True)
v_eye(a, 56, 30, 6, 8.5, look=(0.6, 1.6), lid=True)
a.fill(INK, ell(50, 38, 2.2, 1.6))
a.line(INK, 1.6, P("M 50 39 L 50 40.6"))
v_grin(a, 50, 41, 9, 5)
# scarf
a.shape(RED, INK, 2, P("M 34 46 Q 50 52 66 46 L 66 51 Q 50 57 34 51 Z"))
a.shape(RED, INK, 2, P("M 40 52 L 35 65 L 40 66.5 L 44.5 52.5 Z"))
for x in (40, 46, 52, 58):
    a.line(PAPER, 1.2, P("M", x, 48.5, "L", x, 53.5))
v_blush(a, (37, 37), (63, 37))
aged(a, 5)

# 6 Steepy the teacup, a whole-body teacup character
a = art("teacup", "vintage", "Steepy the teacup", "ティーカップのスティーピー", "찻잔 스티피",
        "A teacup whose whole body is the cup (no separate head, no straw): face on the cup, steam curls for "
        "hair, the saucer worn like a skirt, arms out of the sides doing a little curtsy.")
hose(a, 42, 82, 40, 90, 38, 94)
hose(a, 58, 82, 60, 90, 62, 94)
shoe(a, 37, 95, -1)
shoe(a, 63, 95, 1)
a.shape(SHADE, INK, 2.2, ell(50, 80, 30, 6.5))
a.shape(PAPER, INK, 1.8, ell(50, 78.5, 22, 3.4))
a.line(INK, 3.4, P("M 74 46 Q 88 46 86 58 Q 84 68 70 66"))
hose(a, 26, 50, 12, 46, 10, 34)
ball_hand(a, 10, 32, thumb=(1, -0.3))
hose(a, 72, 56, 84, 70, 90, 62)
ball_hand(a, 90, 61, thumb=(-1, -0.6))
cup = P("M 22 38 L 78 38 Q 78 70 60 77 L 40 77 Q 22 70 22 38 Z")
a.shape(PAPER, INK, INK_W, cup)
a.shape(SHADE, INK, 2, ell(50, 38, 28, 5))
a.fill(INK + "90", ell(50, 38.6, 24, 3))
a.line(RED, 2.2, P("M 25 47 Q 50 52 75 47"))
for x in (30, 40, 50, 60, 70):
    a.fill(RED, ell(x, 50 + (0 if x in (30, 70) else 0.8), 1.3, 1.3))
v_eye(a, 42, 58, 6, 8, look=(-0.8, 1.4), lid=True)
v_eye(a, 58, 58, 6, 8, look=(-0.8, 1.4), lid=True)
v_grin(a, 50, 65.6, 10, 6)
with tagged(a, "fx"):
    a.line(INK, 2.4, P("M 40 30 Q 36 24 41 20 Q 46 16 42 10"))
    a.line(INK, 2.4, P("M 52 30 Q 48 24 53 19 Q 58 14 54 6"))
    a.line(INK, 2.4, P("M 63 30 Q 60 25 64 22"))
v_blush(a, (34, 64), (66, 64))
aged(a, 6)

# 7 Nimbo the cloud, sleepy with a raindrop
a = art("cloud", "vintage", "Nimbo the cloud", "くものニンボ", "구름 님보",
        "A lumpy cloud with happy closed eyes and a big grin, dangling noodle legs, holding a single raindrop "
        "like a balloon.")
hose(a, 42, 66, 40, 80, 34, 88)
hose(a, 58, 66, 62, 80, 66, 88)
shoe(a, 32, 89, -1)
shoe(a, 68, 89, 1)
cloud = P("M 22 64 Q 8 64 10 52 Q 12 42 22 44 Q 20 28 36 28 Q 42 16 56 20 Q 68 14 74 28 Q 90 28 88 44 "
          "Q 96 52 88 60 Q 84 66 74 64 Q 64 70 50 66 Q 36 70 22 64 Z")
a.shape(PAPER, INK, INK_W, cloud)
a.op(SHADE, "-", 0, P("M 10 54 Q 20 66 36 64 Q 50 70 64 64 Q 80 66 90 56 L 90 70 L 10 70 Z"), atop=True)
a.line(INK, 1.6, P("M 22 44 Q 26 46 27 50"))
a.line(INK, 1.6, P("M 74 28 Q 72 32 69 33"))
for x in (40, 60):
    a.line(INK, 2.4, P("M", x - 4.4, 46, "Q", x, 39, x + 4.4, 46))
v_grin(a, 50, 52, 12, 7)
hose(a, 84, 50, 94, 40, 90, 30, 3)
ball_hand(a, 90, 30, r=3, thumb=(-1, 0))
a.line(INK, 1.2, P("M 90 27 L 88 18"))
a.shape(PAPER, INK, 2, P("M 88 2 Q 83 10 83 13 Q 83 18 88 18 Q 93 18 93 13 Q 93 10 88 2 Z"))
a.fill(SHADE, ell(89.6, 13.4, 1.6, 2.4))
hose(a, 16, 52, 6, 60, 10, 70, 3)
ball_hand(a, 10, 71, r=3, thumb=(1, -0.5))
v_blush(a, (29, 52), (71, 52))
aged(a, 7)

# 8 Twinkle the star, kicking up a heel
a = art("star", "vintage", "Twinkle the star", "おほしさまのトゥインクル", "별님 트윙클",
        "A chubby five-point star whose top two points are arms (one with a V sign), the lower points tucked "
        "into hose legs doing a heel-click, starry-eyed and grinning.")
st = star(50, 46, 40, 21, rot=-90, round_=1)
a.shape(PAPER, INK, INK_W, st)
a.op(SHADE, "-", 0, P("M 10 52 Q 30 66 50 64 Q 72 66 92 50 L 92 100 L 10 100 Z"), atop=True)
a.line(INK, INK_W, st)
hose(a, 40, 72, 34, 84, 26, 88)
hose(a, 60, 72, 70, 82, 78, 78)
shoe(a, 24, 89, -1)
shoe(a, 80, 77, 1)
hose(a, 16, 38, 8, 30, 10, 22, 3)
peace_hand(a, 10, 21, r=3.2, angle=-95)
hose(a, 84, 38, 94, 40, 94, 50, 3)
ball_hand(a, 94, 51, r=3.2, thumb=(-1, -0.5))
for x in (42, 58):
    a.shape(PAPER, INK, 1.8, ell(x, 41, 4.2, 6))
    a.fill(INK, star(x + 0.4, 42.5, 3, 1.3))
v_grin(a, 50, 52, 12, 7)
v_blush(a, (33, 49), (67, 49))
aged(a, 8)

# 9 Flash the box camera, snapping
a = art("camera", "vintage", "Flash the camera", "カメラのフラッシュ", "카메라 플래시",
        "An old folding box camera on noodle legs: the lens is its nose, two round eyes on the box, "
        "bellows for a body, and one arm holding up a flash-pan that goes POOF.")
hose(a, 36, 82, 34, 90, 30, 94)
hose(a, 64, 82, 66, 90, 70, 94)
shoe(a, 29, 95, -1)
shoe(a, 71, 95, 1)
hose(a, 22, 62, 10, 70, 16, 78)
ball_hand(a, 16, 79, thumb=(1, -0.6))
a.shape(PAPER, INK, INK_W, P("M 20 40 Q 20 34 26 34 L 74 34 Q 80 34 80 40 L 80 78 Q 80 84 74 84 L 26 84 Q 20 84 20 78 Z"))
a.shape(SHADE, INK, 2, P("M 24 30 L 42 30 L 44 34 L 22 34 Z"))
a.fill(INK, P("M 20 70 L 80 70 L 80 78 Q 80 84 74 84 L 26 84 Q 20 84 20 78 Z"))
for x in range(26, 78, 6):
    a.line(PAPER, 1.1, P("M", x, 72, "L", x + 2, 82))
v_eye(a, 36, 46, 7, 9, look=(1.2, 1))
v_eye(a, 64, 46, 7, 9, look=(-1.2, 1))
a.shape(SHADE, INK, 2.2, ell(50, 56, 10, 10))
a.shape(INK, INK, 1, ell(50, 56, 6, 6))
a.fill(PAPER, ell(47.6, 53.6, 1.8, 1.4))
a.line(INK, 2.2, P("M 38 65 Q 50 75 62 65"))
hose(a, 78, 46, 92, 42, 88, 26, 3.4)
ball_hand(a, 88, 25, thumb=(-1, 0.3))
a.line(INK, 1.8, P("M 82 21 L 94 21"))
a.shape(PAPER, INK, 2, P("M 80 21 Q 76 12 82 12 Q 82 4 89 7 Q 94 1 97 9 Q 100 14 96 21 Z"))
a.fill(SHADE, P("M 84 18 Q 86 12 90 14 Q 92 10 94 16 Z"))
v_blush(a, (27, 55), (73, 55))
aged(a, 9)

# 10 Sweetie the heart, dancing a charleston
a = art("heart", "vintage", "Sweetie the heart", "ハートのスウィーティー", "하트 스위티",
        "A plump heart (faded red with an ink outline) doing the charleston: knees knocked, arms swinging "
        "out, eyelashes and a shy smile.")
with tagged(a, "!alt"):
    hose(a, 42, 80, 52, 86, 42, 93)
    hose(a, 58, 80, 48, 86, 60, 93)
    shoe(a, 38, 94, -1)
    shoe(a, 64, 94, 1)
with tagged(a, "alt"):
    hose(a, 42, 80, 30, 84, 20, 80)
    hose(a, 58, 80, 52, 88, 56, 93)
    shoe(a, 17, 80, -1)
    shoe(a, 58, 94, 1)
hose(a, 18, 46, 6, 54, 12, 66)
wave_hand(a, 12, 67, angle=150)
hose(a, 82, 46, 96, 40, 92, 26)
wave_hand(a, 92, 24, angle=-60)
hd = heart(50, 50, 72)
a.shape(RED, INK, INK_W, hd)
a.op(PAPER + "70", "-", 0, ell(32, 32, 6, 4), atop=True)
a.op(INK + "28", "-", 0, P("M 14 52 Q 40 70 86 50 L 86 100 L 14 100 Z"), atop=True)
for x in (41, 59):
    a.shape(PAPER, INK, 1.8, ell(x, 46, 4.4, 6))
    a.fill(INK, ell(x, 47, 3, 3.8))
    a.fill(PAPER, ell(x - 1, 45.6, 1, 1))
    a.line(INK, 1.4, P("M", x - 3.5, 41, "L", x - 5.2, 38.6))
    a.line(INK, 1.4, P("M", x + 3.5, 41, "L", x + 5.2, 38.6))
v_grin(a, 50, 56, 10, 6)
v_blush(a, (31, 54), (69, 54))
aged(a, 10)

# ---------------------------------------------------------------------------------------------------------------
# Kawaii pack: soft pastel bodies with a cocoa outline, dot eyes with a shine, a little mouth and pink blush.
# Bows, sparkles and hearts take the theme's own colours (pastel mix).

OUT = "#5B3B45"
OW = 2.4
BLUSH = "#FF8FB0A8"
CHEEK = "#FF9DBB"


def k_face(a, cx, cy, gap=13, eye=2.4, mouth="w", blush=True, mouth_dy=4.0, wink=False):
    for k, x in enumerate((cx - gap / 2, cx + gap / 2)):
        if wink and k == 1:
            a.line(OUT, 1.8, P("M", x - 2.4, cy + 0.4, "Q", x, cy - 1.8, x + 2.4, cy + 0.4))
            continue
        with tagged(a, "!blink"):
            a.fill(OUT, ell(x, cy, eye, eye * 1.18))
            a.fill("#FFFFFF", ell(x + eye * 0.35, cy - eye * 0.45, eye * 0.38, eye * 0.38))
        with tagged(a, "blink"):
            a.line(OUT, 1.8, P("M", x - eye, cy + 0.4, "Q", x, cy + eye * 0.9, x + eye, cy + 0.4))
    my = cy + mouth_dy
    if mouth == "w":
        a.line(OUT, 1.6, P("M", cx - 3, my - 0.6, "Q", cx - 1.5, my + 1.8, cx, my, "Q", cx + 1.5, my + 1.8, cx + 3, my - 0.6))
    elif mouth == "o":
        a.shape(OUT, OUT, 1, ell(cx, my + 0.4, 1.4, 1.8))
    elif mouth == "u":
        a.line(OUT, 1.6, P("M", cx - 2.2, my - 0.4, "Q", cx, my + 2.4, cx + 2.2, my - 0.4))
    elif mouth == "open":
        a.shape(OUT, OUT, 1.2, P("M", cx - 2.8, my - 0.6, "Q", cx, my + 4.4, cx + 2.8, my - 0.6, "Z"))
        a.fill(CHEEK, ell(cx, my + 1.4, 1.4, 0.9))
    if blush:
        for x in (cx - gap / 2 - 3.4, cx + gap / 2 + 3.4):
            a.fill(BLUSH, ell(x, cy + 3.6, 3.4, 2))


def k_sparkles(a, *pts):
    for x, y, r in pts:
        a.fill("#FFFFFF", sparkle(x, y, r))


# 1 onigiri
a = art("onigiri", "kawaii", "Onigiri", "おにぎり", "주먹밥",
        "A soft rounded rice triangle with a nori belt, sesame dots and a sleepy-happy ω mouth.")
tri = P("M 50 12 Q 58 12 66 26 L 86 64 Q 92 80 76 84 L 24 84 Q 8 80 14 64 L 34 26 Q 42 12 50 12 Z")
a.shape("#FFFFFF", OUT, OW, tri)
a.op("#F1ECE4", "-", 0, P("M 8 70 Q 50 86 92 70 L 92 90 L 8 90 Z"), atop=True)
a.line(OUT, OW, tri)
a.shape("#2F3B3A", OUT, 1.6, P("M 34 62 L 66 62 L 68 84 L 32 84 Z"))
a.op("#3F5250", "-", 0, P("M 36 64 L 46 64 L 44 82 L 34 82 Z"), atop=True)
for x, y in ((40, 22), (58, 30), (30, 52), (70, 50)):
    a.fill("#E8DCC8", ell(x, y, 1.2, 0.7))
k_face(a, 50, 46, 14)

# 2 mochi
a = art("mochi", "kawaii", "Mochi", "おもち", "찹쌀떡",
        "A squishy daifuku blob dusted in flour, a tiny sakura petal on top, eyes squeezed into happy arcs.")
blob = P("M 14 70 Q 10 40 50 36 Q 90 40 86 70 Q 86 84 50 84 Q 14 84 14 70 Z")
a.fill("#00000010", ell(50, 86, 34, 4))
a.shape("#FFF8F4", OUT, OW, blob)
a.op("#F3E7E3", "-", 0, P("M 10 72 Q 50 84 90 72 L 90 90 L 10 90 Z"), atop=True)
a.line(OUT, OW, blob)
for x, y in ((32, 50), (64, 46), (56, 52), (40, 44), (72, 58)):
    a.fill("#FFFFFF", ell(x, y, 1.2, 1.2))
a.shape("#FFC9DA", OUT, 1.6, heart(50, 33, 12, 0))
for x in (42, 58):
    a.line(OUT, 2, P("M", x - 3, 61, "Q", x, 57, x + 3, 61))
a.line(OUT, 1.6, P("M 47.6 66 Q 50 68.6 52.4 66"))
for x in (33, 67):
    a.fill(BLUSH, ell(x, 65, 4, 2.4))

# 3 dango
a = art("dango", "kawaii", "Dango", "だんご", "당고",
        "Three hanami dango on a stick, pink, white and green; the middle one smiles, the others blush.")
a.line("#C99A63", 4.4, P("M 50 8 L 50 94"))
a.line("#E2BD8A", 1.6, P("M 49 12 L 49 92"))
for y, c in ((24, "#FFC2D4"), (50, "#FFF8F0"), (76, "#C7E6AE")):
    a.shape(c, OUT, OW, ell(50, y, 17, 13.5))
    a.op("#FFFFFF90", "-", 0, ell(43, y - 6, 4, 2.2), atop=True)
k_face(a, 50, 49, 11, 2, "w")
for y in (24, 76):
    a.fill(BLUSH, ell(41, y + 3, 3, 1.8))
    a.fill(BLUSH, ell(59, y + 3, 3, 1.8))
    a.line(OUT, 1.6, P("M 44 " + f(y - 1), "Q 46 " + f(y - 3), "48 " + f(y - 1)))
    a.line(OUT, 1.6, P("M 52 " + f(y - 1), "Q 54 " + f(y - 3), "56 " + f(y - 1)))

# 4 bunny
a = art("bunny", "kawaii", "Usagi", "うさぎ", "토끼",
        "A round white bunny with tall pink-lined ears, one tipped over, little paws peeking out at the bottom.")
for d, inner in (("M 34 40 Q 24 6 34 4 Q 44 4 44 38 Z", "M 35 34 Q 30 12 35 10 Q 40 10 40 34 Z"),
                 ("M 56 38 Q 60 10 72 8 Q 84 10 66 42 Z", "M 60 34 Q 64 16 71 14 Q 76 16 65 36 Z")):
    a.shape("#FFFFFF", OUT, OW, d)
    a.fill("#FFD0DE", inner)
bb = P("M 18 64 Q 18 34 50 34 Q 82 34 82 64 Q 82 90 50 90 Q 18 90 18 64 Z")
a.shape("#FFFFFF", OUT, OW, bb)
a.op("#F2ECF4", "-", 0, P("M 14 74 Q 50 92 86 74 L 86 96 L 14 96 Z"), atop=True)
a.line(OUT, OW, bb)
k_face(a, 50, 58, 16, 2.6, "w")
for x in (36, 64):
    a.shape("#FFFFFF", OUT, 1.8, ell(x, 82, 5.4, 3.8))
    a.fill("#FFD0DE", ell(x, 82.4, 2, 1.4))

# 5 cat
a = art("cat", "kawaii", "Neko", "ねこ", "고양이",
        "A calico loaf-cat with an orange patch over one ear, a waving tail and a cat-mouth smile.")
a.line(OUT, 6.8, P("M 76 78 Q 94 74 90 56"))
a.line("#F6B26B", 3.6, P("M 76 78 Q 94 74 90 56"))
catk = P("M 22 40 L 22 18 Q 23 14 27 17 L 38 28 Q 50 25 62 28 L 73 17 Q 77 14 78 18 L 78 40 "
         "Q 86 52 82 70 Q 78 88 50 88 Q 22 88 18 70 Q 14 52 22 40 Z")
a.shape("#FFF1DC", OUT, OW, catk)
a.op("#F6B26B", "-", 0, P("M 50 20 L 80 10 L 90 40 Q 70 46 58 36 Q 52 30 50 20 Z"), atop=True)
a.op("#5B4646", "-", 0, ell(26, 76, 9, 7), atop=True)
a.fill("#FFC2D4", P("M 25 22 L 33 29 L 26 33 Z"))
a.fill("#FFC2D4", P("M 75 22 L 67 29 L 74 33 Z"))
k_face(a, 50, 52, 18, 2.6, "w")
for s in (-1, 1):
    a.line(OUT, 1.2, P("M", 50 + s * 20, 56, "L", 50 + s * 28, 54))
    a.line(OUT, 1.2, P("M", 50 + s * 20, 59, "L", 50 + s * 28, 60))

# 6 shiba
a = art("shiba", "kawaii", "Shiba", "しば犬", "시바견",
        "A smiling shiba inu face-and-body bean: toasted orange with a cream muzzle and eyebrow dots, "
        "a curly tail and a tongue-out grin.")
a.shape("#F2A65A", OUT, OW, P("M 74 60 Q 92 58 88 44 Q 84 36 78 42 Q 76 48 82 48"))
a.line(OUT, OW, P("M 74 60 Q 92 58 88 44 Q 84 36 78 42 Q 76 48 82 48"))
sh = P("M 22 38 L 24 16 Q 25 12 29 15 L 40 26 Q 50 23 60 26 L 71 15 Q 75 12 76 16 L 78 38 "
       "Q 86 50 82 68 Q 78 88 50 88 Q 22 88 18 68 Q 14 50 22 38 Z")
a.shape("#F2A65A", OUT, OW, sh)
a.op("#FFF6EA", "-", 0, P("M 30 46 Q 34 40 42 44 Q 50 50 58 44 Q 66 40 70 46 Q 76 60 70 74 Q 62 92 50 92 Q 38 92 30 74 Q 24 60 30 46 Z"), atop=True)
a.fill("#FFF6EA", P("M 27 20 L 36 28 L 28 32 Z"))
a.fill("#FFF6EA", P("M 73 20 L 64 28 L 72 32 Z"))
a.fill("#FFF6EA", ell(40, 40, 2.4, 1.6))
a.fill("#FFF6EA", ell(60, 40, 2.4, 1.6))
k_face(a, 50, 50, 18, 2.6, "open", mouth_dy=7)
a.fill(OUT, ell(50, 55, 2.6, 1.8))

# 7 strawberry
a = art("strawberry", "kawaii", "Ichigo", "いちご", "딸기",
        "A plump strawberry with a leafy cap like a little hat, seed freckles and a happy open smile.")
berry = P("M 50 90 Q 22 76 16 50 Q 14 30 34 28 Q 44 28 50 32 Q 56 28 66 28 Q 86 30 84 50 Q 78 76 50 90 Z")
a.shape("#FF7D98", OUT, OW, berry)
a.op("#FFFFFF60", "-", 0, ell(30, 42, 5, 3), atop=True)
for x, y in ((28, 54), (40, 68), (60, 68), (72, 54), (50, 78), (36, 40), (64, 40), (50, 62)):
    if (x, y) != (50, 62):
        a.fill("#FFE6A0", P("M", x, y - 1.6, "Q", x + 1.2, y, x, y + 1.6, "Q", x - 1.2, y, x, y - 1.6, "Z"))
leaf = P("M 50 32 Q 38 34 28 28 Q 38 24 44 24 Q 40 18 46 16 Q 50 20 50 22 Q 50 20 54 16 Q 60 18 56 24 "
         "Q 62 24 72 28 Q 62 34 50 32 Z")
a.shape("#8FD18B", OUT, 2, leaf)
a.line(OUT, 2.2, P("M 50 22 Q 50 14 54 10"))
k_face(a, 50, 50, 16, 2.4, "open", mouth_dy=4.6)

# 8 cloud
a = art("cloud", "kawaii", "Kumo", "くも", "구름",
        "A fluffy white cloud smiling with closed eyes, three pastel raindrops (blue, pink, mint) falling from it.")
ck = P("M 24 74 Q 10 74 10 62 Q 10 50 22 50 Q 22 34 38 34 Q 46 22 60 28 Q 74 26 78 40 Q 92 42 90 58 "
       "Q 92 74 76 74 Z")
a.shape("#FFFFFF", OUT, OW, ck)
a.op("#E6F2FF", "-", 0, P("M 6 66 Q 50 80 94 64 L 94 80 L 6 80 Z"), atop=True)
a.line(OUT, OW, ck)
for x, y, c in ((30, 84, "#B9DAFF"), (50, 89, "#FFB7C9"), (70, 84, "#BDE7C1")):
    a.shape(c, OUT, 1.6, P("M", x, y - 8, "Q", x + 5.4, y, x, y + 3, "Q", x - 5.4, y, x, y - 8, "Z"))
k_sparkles(a, (16, 30, 5))
a.op("-", OUT, 1.2, sparkle(16, 30, 5))
for x in (42, 60):
    a.line(OUT, 2, P("M", x - 3, 54, "Q", x, 51, x + 3, 54))
a.line(OUT, 1.6, P("M 48 59 Q 51 62 54 59"))
a.fill(BLUSH, ell(35, 60, 3.6, 2))
a.fill(BLUSH, ell(67, 60, 3.6, 2))

# 9 star (no face: owner decision)
a = art("star", "kawaii", "Hoshi", "ほし", "별",
        "A plain cream star with soft points, a pink sparkle above it and a blue one below.")


def soft_star(cx, cy, r_out, r_in, tip=0.2, dip=0.1):
    """Straight-sided star with rounded tips and slightly rounded inner corners."""
    pts = []
    for k in range(10):
        r, t = (r_in if k % 2 else r_out), math.radians(-90 + 36 * k)
        pts.append((cx + r * math.cos(t), cy + r * math.sin(t)))
    along = lambda p, q, t: (p[0] + (q[0] - p[0]) * t, p[1] + (q[1] - p[1]) * t)
    d = []
    for k, p in enumerate(pts):
        cut = dip if k % 2 else tip
        d += ["L" if k else "M", *along(p, pts[k - 1], cut), "Q", *p, *along(p, pts[(k + 1) % 10], cut)]
    return P(*d, "Z")


STAR_OUT = "#4A3D42"
a.shape("#FBF0D2", STAR_OUT, 2.6, soft_star(50, 54, 40, 22, tip=0.28, dip=0.14))
with tagged(a, "fx"):
    a.shape("#FBD9E4", STAR_OUT, 1.8, sparkle(87, 17, 8, thin=0.7))
    a.shape("#BFDDFB", STAR_OUT, 1.8, sparkle(12, 86, 7, thin=0.7))

# 10 ghost
a = art("ghost", "kawaii", "Obake", "おばけ", "유령",
        "A tiny lavender-white ghost with a wavy hem, little nubby arms up in a happy 'boo!' with an open smile.")
gh = P("M 22 50 Q 22 16 50 16 Q 78 16 78 50 L 80 82 Q 74 88 68 82 Q 62 90 56 84 Q 50 90 44 84 "
       "Q 38 90 32 82 Q 26 88 20 82 Z")
a.shape("#FFFFFF", OUT, OW, P("M 24 54 Q 10 52 12 42 Q 18 40 24 46 Z"))
a.shape("#FFFFFF", OUT, OW, P("M 76 54 Q 90 52 88 42 Q 82 40 76 46 Z"))
a.shape("#FFFFFF", OUT, OW, gh)
a.op("#EEE6FF", "-", 0, P("M 62 18 Q 80 26 80 50 L 82 90 L 70 90 Q 74 56 62 18 Z"), atop=True)
a.line(OUT, OW, gh)
k_face(a, 48, 46, 14, 2.6, "open", mouth_dy=5)

# 11 teacup
a = art("teacup", "kawaii", "Ocha", "おちゃ", "찻잔",
        "A round teacup with a heart on its side in the theme colour, steam curling into a heart, napping face.")
a.shape("#FFFFFF", OUT, OW, ell(50, 82, 34, 7))
a.line(OUT, 6.2, P("M 76 48 Q 92 48 90 60 Q 88 72 74 70"))
a.line("#FFFFFF", 2.4, P("M 76 48 Q 92 48 90 60 Q 88 72 74 70"))
cupk = P("M 18 42 L 82 42 Q 82 78 60 82 L 40 82 Q 18 78 18 42 Z")
a.shape("#FFFFFF", OUT, OW, cupk)
a.fill("popL", P("M 21.6 66 Q 50 71 78.4 66 Q 74 80 60 82 L 40 82 Q 26 80 21.6 66 Z"))
a.line(OUT, OW, cupk)
a.shape("#C8E8B8", OUT, 2, ell(50, 42, 32, 5.2))
a.shape("pop", OUT, 1.4, heart(70, 56, 9, 0.2))
for x in (38, 54):
    a.line(OUT, 2, P("M", x - 3, 56, "Q", x, 59, x + 3, 56))
a.line(OUT, 1.6, P("M 44 62 Q 46 64 48 62"))
a.fill(BLUSH, ell(31, 60, 3.4, 2))
a.fill(BLUSH, ell(61, 63, 3, 1.8))
with tagged(a, "fx"):
    a.line("pop2L", 2.6, P("M 44 34 Q 38 28 44 22 Q 50 16 46 10"))
    a.op("pop2L", OUT, 1.2, heart(60, 20, 12, -0.2))

# 12 bow
a = art("bow", "kawaii", "Ribbon", "リボン", "리본",
        "A big puffy hair bow in the theme colour with satin shine and polka dots.")
a.shape("pop", OUT, OW, P("M 46 50 L 34 86 L 42 82 L 46 90 L 52 54 Z"))
a.shape("pop", OUT, OW, P("M 54 50 L 66 86 L 58 82 L 54 90 L 48 54 Z"))
a.shape("popL", OUT, OW, P("M 50 50 Q 30 22 12 30 Q 4 50 12 68 Q 30 76 50 50 Z"))
a.shape("popL", OUT, OW, P("M 50 50 Q 70 22 88 30 Q 96 50 88 68 Q 70 76 50 50 Z"))
a.op("pop", "-", 0, P("M 50 50 Q 30 62 14 64 L 14 80 L 86 80 L 86 64 Q 70 62 50 50 Z"), atop=True)
for x, y in ((22, 42), (30, 56), (78, 42), (70, 56), (18, 54), (82, 54)):
    a.op("#FFFFFFB0", "-", 0, ell(x, y, 2.2, 2.2), atop=True)
a.op("#FFFFFFA0", "-", 0, ell(24, 34, 5, 2.4), atop=True)
a.shape("pop", OUT, OW, P("M 42 42 Q 50 38 58 42 Q 62 50 58 58 Q 50 62 42 58 Q 38 50 42 42 Z"))
a.op("#FFFFFF90", "-", 0, ell(46, 45, 2.6, 1.4), atop=True)

# 13 sparkles
a = art("sparkles", "kawaii", "Kira kira", "キラキラ", "반짝반짝",
        "A cluster of four-point sparkles and dots in the theme colours, for the corners of a shot.")
for (x, y, r), tone in (((40, 44, 30), "pop2L"), ((76, 22, 14), "popL"), ((76, 74, 12), "pop2"), ((18, 82, 9), "pop")):
    a.shape(tone, OUT, 2, sparkle(x, y, r))
    a.op("#FFFFFFB0", "-", 0, ell(x - r * 0.12, y - r * 0.3, r * 0.08, r * 0.2), atop=True)
for x, y, r, t in ((14, 16, 3, "popL"), (60, 90, 2.6, "pop2L"), (92, 46, 2.4, "popL"), (54, 10, 2, "pop2")):
    a.shape(t, OUT, 1.4, ell(x, y, r, r))

# 14 hearts
a = art("hearts", "kawaii", "Hearts", "ハート", "하트",
        "Three tumbling glossy hearts in the theme colours, big, medium and tiny.")
for (x, y, w, t), tone in (((44, 52, 58, -0.18), "pop"), ((80, 24, 26, 0.3), "pop2L"), ((80, 80, 18, 0.2), "popL"), ((16, 18, 14, -0.3), "pop2")):
    a.shape(tone, OUT, 2.2, heart(x, y, w, t))
    a.op("#FFFFFFB0", "-", 0, ell(x - w * 0.24, y - w * 0.2, w * 0.1, w * 0.06), atop=True)

# ---------------------------------------------------------------------------------------------------------------
# Budgies pack: chubby kawaii budgerigars in many colours (lots of yellow). Each has a cere above the beak, a
# cheek patch with blush, and a palette-driven face mask, wing scallops and tail. Badges and music notes use the
# theme's colours, so this pack is cached per theme.

BIRD_OUT = "#4A3540"
BEAK = "#F7D88C"
FEET = "#F4A9B4"
NOTE = "#6B5BD6"

# body, mask (head), wing, bars (wing scallops / crown), tail, cere, cheek patch
BUDGIE = {
    "lutino":  dict(body="#FFE14D", mask="#FFF4A8", wing="#FFEC8A", bars="#E8C23A", tail="#F5CF3C", cere="#F2BFAE", cheek="#ECE6FF", spots=False),
    "lemon":   dict(body="#FFF07A", mask="#FFFBD0", wing="#FFF4A6", bars="#E9D560", tail="#F3E06A", cere="#F2BFAE", cheek="#E6E0FF", spots=False),
    "buttercup": dict(body="#FFC93C", mask="#FFE88A", wing="#FFD966", bars="#E0A52A", tail="#F2B233", cere="#6C8FE8", cheek="#D8CCFF", spots=False),
    "green":   dict(body="#8ED255", mask="#FFE14D", wing="#FFE680", bars="#3A3434", tail="#3D6FB0", cere="#6C8FE8", cheek="#6B5BD6", spots=True),
    "sky":     dict(body="#7CC8F2", mask="#FFFFFF", wing="#FFFFFF", bars="#3A3434", tail="#2F5FA8", cere="#5E7FE0", cheek="#6B5BD6", spots=True),
    "cobalt":  dict(body="#3F72D6", mask="#FFFFFF", wing="#F4F6FF", bars="#2E2A30", tail="#243F8C", cere="#E8C3A8", cheek="#6B5BD6", spots=True),
    "violet":  dict(body="#9A72E0", mask="#FFFFFF", wing="#F6F0FF", bars="#2E2A30", tail="#5B3FA8", cere="#5E7FE0", cheek="#5B48C8", spots=True),
    "white":   dict(body="#FFFFFF", mask="#FFFFFF", wing="#F6F6FA", bars="#E2E0EC", tail="#EEEEF6", cere="#F2BFAE", cheek="#E4DEF8", spots=False),
    "pink":    dict(body="#F5B3D6", mask="#FFF2F8", wing="#FFE6F2", bars="#C687B0", tail="#B37CC9", cere="#F2BFAE", cheek="#A97BE0", spots=True),
    "grey":    dict(body="#A8AEB8", mask="#FFFFFF", wing="#F2F2F4", bars="#3A3434", tail="#59616C", cere="#5E7FE0", cheek="#7C80A0", spots=True),
    "pied":    dict(body="#8ED255", mask="#FFE14D", wing="#FFE680", bars="#3A3434", tail="#3D6FB0", cere="#F2BFAE", cheek="#6B5BD6", spots=True,
                    patches="#FFE14D"),
    "rainbow": dict(body="#7CC8F2", mask="#FFE14D", wing="#FFF4C2", bars="#8E6BD9", tail="#9A72E0", cere="#6C8FE8", cheek="#6B5BD6", spots=False,
                    rainbow=["#FFE14D", "#9BE07A", "#7CC8F2", "#9A72E0"]),
}


def _num_tokens(d):
    return re.findall(r"[MLQCZO]|-?\d+(?:\.\d+)?", d)


def rot_about(d, px, py, deg):
    """Turns a path about (px, py) by deg degrees (clockwise on screen)."""
    if not deg:
        return d
    ca, sa = math.cos(math.radians(deg)), math.sin(math.radians(deg))
    return xform(d, lambda x, y: (px + (x - px) * ca - (y - py) * sa, py + (x - px) * sa + (y - py) * ca))


def tf(d, x, y, s, rot=0.0, flip=False):
    """Moves a path drawn around (50, 50) to (x, y), scaled by s, rotated rot degrees, optionally mirrored."""
    ca, sa = math.cos(math.radians(rot)), math.sin(math.radians(rot))
    def pt(px, py):
        dx, dy = (px - 50) * s, (py - 50) * s
        if flip: dx = -dx
        return (x + dx * ca - dy * sa, y + dx * sa + dy * ca)
    return xform(d, pt)


def xform(d, pt):
    """Maps every point of a path through pt(x, y); ellipses become four curves so they turn and stretch too."""
    toks = _num_tokens(d)
    out, i = [], 0
    counts = {"M": 1, "L": 1, "Q": 2, "C": 3}
    while i < len(toks):
        c = toks[i]; i += 1
        if c == "Z":
            out.append("Z")
        elif c == "O":
            cx, cy, rx, ry = (float(t) for t in toks[i:i + 4]); i += 4
            k = 0.5523
            ps = [(cx + rx, cy), (cx, cy + ry), (cx - rx, cy), (cx, cy - ry)]
            ctrl = [((cx + rx, cy + k * ry), (cx + k * rx, cy + ry)), ((cx - k * rx, cy + ry), (cx - rx, cy + k * ry)),
                    ((cx - rx, cy - k * ry), (cx - k * rx, cy - ry)), ((cx + k * rx, cy - ry), (cx + rx, cy - k * ry))]
            out.append(P("M", *pt(*ps[0])))
            for n in range(4):
                c1, c2 = ctrl[n]
                out.append(P("C", *pt(*c1), *pt(*c2), *pt(*ps[(n + 1) % 4])))
            out.append("Z")
        else:
            n = counts[c]
            vals = [float(t) for t in toks[i:i + 2 * n]]; i += 2 * n
            pts = []
            for k2 in range(n):
                pts += list(pt(vals[2 * k2], vals[2 * k2 + 1]))
            out.append(P(c, *pts))
    return " ".join(out)


class Place:
    """Draws into an Art through a transform."""
    def __init__(self, a, x=50, y=50, s=1.0, rot=0.0, flip=False):
        self.a, self.x, self.y, self.s, self.rot, self.flip = a, x, y, s, rot, flip

    def shape(self, fill, stroke, width, d, atop=False):
        self.a.op(fill, stroke, width * self.s, tf(d, self.x, self.y, self.s, self.rot, self.flip), atop)

    def fill(self, tone, d):
        self.shape(tone, "-", 0, d)

    def line(self, tone, width, d):
        self.shape("-", tone, width, d)


def note(a, x, y, s=1.0, tone_=NOTE, double=False):
    with tagged(a, "fx"):
        _note(a, x, y, s, tone_, double)


def _note(a, x, y, s, tone_, double):
    q = Place(a, x, y, s)
    q.fill(tone_, ell(46, 58, 4.4, 3.4))
    q.line(tone_, 2.2, "M 50 57 L 50 42")
    if double:
        q.fill(tone_, ell(60, 55, 4.4, 3.4))
        q.line(tone_, 2.2, "M 64 54 L 64 39")
        q.shape(tone_, tone_, 1.2, "M 50 42 L 64 39 L 64 43 L 50 46 Z")
    else:
        q.line(tone_, 2.2, "M 50 42 Q 56 44 57 50")


def zzz(a, x, y, s=1.0):
    with tagged(a, "fx"):
        _zzz(a, x, y, s)


def _zzz(a, x, y, s):
    q = Place(a, x, y, s)
    for dx, dy, k in ((0, 0, 1.0), (9, -9, 0.75), (16, -17, 0.55)):
        w = 7 * k
        q.line(NOTE, 2.2, P("M", 46 + dx, 46 + dy, "L", 46 + dx + w, 46 + dy, "L", 46 + dx, 46 + dy + w, "L", 46 + dx + w, 46 + dy + w))


def budgie(a, kind, x=50, y=50, s=1.0, rot=0.0, flip=False, eyes="open", beak="closed", wings="down",
           feet="two", fluff=False):
    pal = BUDGIE[kind]
    q = Place(a, x, y, s, rot, flip)
    w = 39 if fluff else 34
    L, R = 50 - w, 50 + w
    top = P("M", L, 56, "C", L, 30, 30, 13, 50, 13, "C", 70, 13, R, 30, R, 56)
    bottom = P("C", R, 82, 72, 93, 50, 93, "C", 28, 93, L, 82, L, 56)
    body = top + " " + bottom + " Z"
    cap = top + " " + P("Q", 50, 74, L, 56) + " Z"
    O = BIRD_OUT
    # tail behind
    q.shape(pal["tail"], O, 2.2, "M 44 84 L 43.6 99 Q 50 102 56.4 99 L 56 84 Z")
    q.line(O, 1.4, "M 50 90 L 50 98")
    # Each wing (left, right) is "down" (folded), "up" (flapping), "wave" (raised, swinging), "peace" (raised, tip in a V)
    # or "hold" (folded, tips forward). Raised wings go behind the body.
    sides = (wings, wings) if isinstance(wings, str) else wings

    def raised(side, turn):
        sx = lambda v: 50 + side * (v - 50)
        down = lambda d: rot_about(d, sx(66), 55, side * turn)
        d = P("M", sx(66), 50, "Q", sx(82), 22, sx(98), 14, "Q", sx(100), 30, sx(94), 38, "Q", sx(98), 44, sx(90), 52,
              "Q", sx(92), 60, sx(80), 64, "Q", sx(72), 66, sx(66), 60, "Z")
        q.shape(pal["wing"], O, 2.2, down(d))
        for (u, v) in ((86, 26), (84, 40), (78, 52)):
            q.line(pal["bars"], 1.6, down(P("M", sx(u - 5), v + 1, "Q", sx(u), v + 5, sx(u + 5), v - 1)))
        return sx, down

    for side, kind_ in zip((-1, 1), sides):
        if kind_ == "up":
            for tag, turn in (("!flap", 0), ("flap", 34)):
                with tagged(a, tag):
                    raised(side, turn)
        elif kind_ == "wave":
            for tag, turn in (("!alt", 0), ("alt", 20)):
                with tagged(a, tag):
                    raised(side, turn)
        elif kind_ == "peace":
            sx, down = raised(side, 0)
            q.shape(pal["wing"], O, 2, P("M", sx(92), 18, "Q", sx(86), 10, sx(89), 3, "Q", sx(94), 5, sx(96), 16, "Z"))
            q.shape(pal["wing"], O, 2, P("M", sx(96), 18, "Q", sx(98), 9, sx(104), 5, "Q", sx(105), 12, sx(99), 20, "Z"))
    q.shape(pal["body"], O, 2.4, body)
    if "rainbow" in pal:
        for k, c in enumerate(pal["rainbow"]):
            yy = 52 + k * 11
            q.shape(c, "-", 0, P("M", 0, yy, "L", 100, yy - 4, "L", 100, yy + 12, "L", 0, yy + 16, "Z"), atop=True)
    if "patches" in pal:
        for d in ("M 20 66 Q 30 58 38 68 Q 36 80 26 80 Q 18 76 20 66 Z", "M 60 76 Q 70 70 78 78 Q 74 88 64 86 Z"):
            q.shape(pal["patches"], "-", 0, d, atop=True)
    q.line(O, 2.4, body)
    q.shape(pal["mask"], "-", 0, cap)
    q.line(O, 2.4, top)
    # crown bars
    if pal["bars"] and kind not in ("lutino", "lemon", "white", "buttercup"):
        for (u, v) in ((26, 34), (30, 27), (74, 34), (70, 27)):
            q.line(pal["bars"], 1.4, P("M", u - 3, v, "Q", u, v + 2.6, u + 3, v))
    # folded wings on the sides
    for side, kind_ in zip((-1, 1), sides):
        if kind_ in ("down", "hold"):
            sx = lambda v: 50 + side * (v - 50)
            d = P("M", sx(w + 50 - 6), 50, "Q", sx(w + 50 + 4), 62, sx(w + 50 - 2), 80, "Q", sx(w + 50 - 8), 88, sx(w + 50 - 14), 80,
                  "Q", sx(w + 50 - 16), 64, sx(w + 50 - 6), 50, "Z")
            q.shape(pal["wing"], O, 2.2, d)
            for v in (60, 68, 76):
                u = w + 50 - 8
                q.line(pal["bars"], 1.5, P("M", sx(u - 3.6), v, "Q", sx(u), v + 3, sx(u + 3.6), v))
    # feet
    if feet == "two":
        for fx in (41, 59):
            q.shape(FEET, O, 1.6, ell(fx - 2.4, 93, 2.6, 2.2))
            q.shape(FEET, O, 1.6, ell(fx + 2.4, 93, 2.6, 2.2))
    elif feet == "one":
        q.shape(FEET, O, 1.6, ell(47.6, 94, 2.6, 2.2))
        q.shape(FEET, O, 1.6, ell(52.4, 94, 2.6, 2.2))
    if "hold" in sides:
        q.shape("pop", O, 2, P("M 35 63 L 65 63 Q 68 63 68 66 L 68 82 Q 68 85 65 85 L 35 85 Q 32 85 32 82 L 32 66 Q 32 63 35 63 Z"))
        q.shape("popL", O, 1.6, P("M 37 59 L 46 59 L 46 63 L 37 63 Z"))
        q.shape("#FFFFFF", O, 1.8, ell(50, 74, 7.6, 7.6))
        q.shape("#3A3440", O, 1.2, ell(50, 74, 4.6, 4.6))
        q.fill("#FFFFFF", ell(48.4, 72.4, 1.4, 1.4))
        q.fill("#FFF4A8", ell(61.6, 67.6, 2, 1.6))
        for side in (-1, 1):
            q.shape(pal["wing"], O, 1.8, ell(50 + side * 19, 74, 4.4, 6))
    # cheek patch with blush
    for cx in (33, 67):
        q.fill("#FF9DBB80", ell(cx, 53, 6, 4))
        q.fill(pal["cheek"], ell(cx, 54, 3.4, 3))
    if pal["spots"]:
        for (u, v) in ((42, 63), (50, 65.4), (58, 63)):
            q.fill("#2E2A30", ell(u, v, 1.5, 1.5))
    # eyes
    for k, ex in enumerate((39, 61)):
        if eyes == "closed" or (eyes == "wink" and k == 1):
            q.line(O, 2.2, P("M", ex - 3.6, 40, "Q", ex, 43.6, ex + 3.6, 40))
        elif eyes == "happy":
            q.line(O, 2.2, P("M", ex - 3.6, 42, "Q", ex, 37, ex + 3.6, 42))
        elif eyes == "wide":
            # delighted, sparkly eyes: big dark pupils with two shines
            q.fill(O, ell(ex, 40, 4.2, 4.8))
            q.fill("#FFFFFF", ell(ex + 1.4, 38.2, 1.6, 1.6))
            q.fill("#FFFFFF", ell(ex - 1.4, 42.2, 0.8, 0.8))
        else:
            with tagged(a, "!blink"):
                q.fill(O, ell(ex, 40, 3.4, 4))
                q.fill("#FFFFFF", ell(ex + 1.2, 38.4, 1.3, 1.3))
                q.fill("#FFFFFF", ell(ex - 1.2, 42, 0.6, 0.6))
            with tagged(a, "blink"):
                q.line(O, 2.2, P("M", ex - 3.6, 40, "Q", ex, 43.6, ex + 3.6, 40))
    # beak, cere
    if beak == "heart":
        q.shape("#FF6F91", O, 1.8, heart(50, 56, 13))
        q.fill("#FFFFFF90", ell(46.6, 53.4, 1.4, 0.9))
    if beak == "open":
        q.fill("#7A3346", ell(50, 51.4, 2.6, 2.6))
        q.shape(BEAK, O, 1.4, "M 46.6 46 Q 50 45 53.4 46 Q 52.8 50.4 50 51.6 Q 47.2 50.4 46.6 46 Z")
        q.shape(BEAK, O, 1.4, "M 47.6 53 Q 50 52.2 52.4 53 Q 51.6 56 50 56.6 Q 48.4 56 47.6 53 Z")
    else:
        q.shape(BEAK, O, 1.4, "M 46.4 46 Q 50 45 53.6 46 Q 53.2 51.6 50 54 Q 46.8 51.6 46.4 46 Z")
    q.shape(pal["cere"], O, 1.4, ell(50, 45, 4, 2.2))


def badge(a, x=50, y=50, r=46):
    a.shape("popL", BIRD_OUT, 2.4, ell(x, y, r, r))
    a.line("#FFFFFFC0", 2.2, ell(x, y, r - 5, r - 5))
    for (u, v, rr) in ((x - r * 0.62, y - r * 0.5, 4.4), (x + r * 0.6, y - r * 0.56, 3.4), (x + r * 0.7, y + r * 0.3, 2.6)):
        a.fill("#FFFFFF", sparkle(u, v, rr))


def bird(key, en, ja, ko, about):
    return art(key, "budgies", en, ja, ko, about)


b = bird("lutinoFluff", "Fluffy lemon drop", "ふわふわ きいろインコ", "뽀송 노랑 잉꼬",
         "A lutino (all-yellow) budgie fluffed up into a round ball, happy closed eyes.")
budgie(b, "lutino", 50, 50, 0.98, fluff=True, eyes="happy")
b = bird("lutinoTilt", "Curious yellow", "くびかしげ きいろ", "갸우뚱 노랑",
         "A lutino budgie tilting its head with big shiny eyes.")
budgie(b, "lutino", 50, 51, 0.92, rot=-16)
b = bird("lutinoSing", "Yellow sings", "うたう きいろ", "노래하는 노랑",
         "A lutino budgie singing with its beak open, music notes floating up.")
budgie(b, "lutino", 46, 54, 0.86, beak="open", eyes="happy")
note(b, 82, 24, 0.7, "pop", double=True)
note(b, 14, 20, 0.55, "pop2")
b = bird("lutinoSleep", "Sleepy yellow", "ねむねむ きいろ", "졸린 노랑",
         "A lutino budgie asleep on one leg, fluffed, with z z z.")
budgie(b, "lutino", 46, 54, 0.86, eyes="closed", feet="one", fluff=True)
zzz(b, 80, 26, 0.8)
b = bird("lutinoHeart", "Yellow with love", "ハートをくわえた きいろ", "하트 문 노랑",
         "A lutino budgie holding a pink heart in its beak.")
budgie(b, "lutino", 50, 50, 0.94, beak="heart")
b = bird("lutinoFly", "Yellow flies", "とぶ きいろ", "나는 노랑",
         "A lutino budgie flying, both wings spread wide, feet tucked.")
budgie(b, "lutino", 50, 54, 0.78, rot=-8, wings="up", feet="none", eyes="happy")
b = bird("lutinoPeek", "Peekaboo yellow", "ひょっこり きいろ", "빼꼼 노랑",
         "A lutino budgie peeking over a ledge in the theme colour, toes gripping the edge.")
budgie(b, "lutino", 50, 60, 1.0, feet="none")
b.shape("popL", BIRD_OUT, 2.4, P("M 4 74 Q 4 70 8 70 L 92 70 Q 96 70 96 74 L 96 96 Q 96 99 92 99 L 8 99 Q 4 99 4 96 Z"))
for fx in (38, 62):
    for dx in (-3, 0, 3):
        b.shape(FEET, BIRD_OUT, 1.4, ell(fx + dx, 70.5, 1.8, 2.6))
b = bird("lutinoBadge", "Yellow badge", "きいろ バッジ", "노랑 배지",
         "A lutino budgie in a round badge with sparkles.")
badge(b)
budgie(b, "lutino", 50, 54, 0.7, eyes="happy")
b = bird("lemonSparkle", "Lemon sparkle", "レモン キラキラ", "레몬 반짝",
         "A pale lemon budgie winking among sparkles.")
budgie(b, "lemon", 48, 54, 0.86, eyes="wink")
with tagged(b, "fx"):
    for (u, v, r) in ((86, 18, 7), (12, 26, 5), (88, 70, 4)):
        b.shape("pop2L", BIRD_OUT, 1.4, sparkle(u, v, r))
b = bird("buttercup", "Buttercup", "バターカップ", "버터컵",
         "A deep golden-yellow budgie, fluffed and content.")
budgie(b, "buttercup", 50, 50, 0.98, fluff=True)
b = bird("greenSit", "Wild green", "みどり と きいろ", "초록 노랑 잉꼬",
         "The wild-type budgie: green body, yellow face, black throat spots and scalloped wings.")
budgie(b, "green", 50, 50, 0.96)
b = bird("greenSing", "Green sings", "うたう みどり", "노래하는 초록",
         "A green-and-yellow budgie singing a song.")
budgie(b, "green", 54, 54, 0.86, beak="open", eyes="happy", flip=True)
note(b, 16, 22, 0.7, "pop", double=True)
b = bird("greenTilt", "Green wonders", "くびかしげ みどり", "갸우뚱 초록",
         "A green-and-yellow budgie tilting its head the other way.")
budgie(b, "green", 50, 51, 0.92, rot=16)
b = bird("greenFly", "Green flies", "とぶ みどり", "나는 초록",
         "A green-and-yellow budgie in flight, wings up.")
budgie(b, "green", 50, 54, 0.78, rot=8, wings="up", feet="none")
b = bird("greenSleep", "Green naps", "おひるね みどり", "낮잠 초록",
         "A green-and-yellow budgie napping on one leg.")
budgie(b, "green", 46, 54, 0.86, eyes="closed", feet="one", fluff=True)
zzz(b, 80, 26, 0.8)
b = bird("skySit", "Sky blue", "そらいろ", "하늘색",
         "A sky-blue budgie with a white face and blue cere.")
budgie(b, "sky", 50, 50, 0.96)
b = bird("skyHeart", "Sky blue love", "ハートの そらいろ", "하트 하늘색",
         "A sky-blue budgie with a heart in its beak, eyes smiling.")
budgie(b, "sky", 50, 50, 0.94, beak="heart", eyes="happy")
b = bird("cobaltTilt", "Cobalt", "コバルト", "코발트",
         "A deep cobalt-blue budgie with a head tilt.")
budgie(b, "cobalt", 50, 51, 0.92, rot=-14)
b = bird("cobaltFly", "Cobalt flies", "とぶ コバルト", "나는 코발트",
         "A cobalt budgie flying with wings wide open.")
budgie(b, "cobalt", 50, 54, 0.78, rot=-6, wings="up", feet="none", eyes="happy")
b = bird("violetSing", "Violet sings", "うたう バイオレット", "노래하는 보라",
         "A violet budgie trilling, notes around it.")
budgie(b, "violet", 46, 54, 0.86, beak="open")
note(b, 84, 22, 0.7, "pop")
note(b, 84, 56, 0.5, "pop2")
b = bird("violetBadge", "Violet badge", "バイオレット バッジ", "보라 배지",
         "A violet budgie in a round badge.")
badge(b)
budgie(b, "violet", 50, 54, 0.7, eyes="wink")
b = bird("whiteSleep", "Snowball", "ゆきだま", "눈덩이",
         "An all-white budgie asleep, puffed up like a snowball.")
budgie(b, "white", 46, 54, 0.86, eyes="closed", feet="one", fluff=True)
zzz(b, 80, 26, 0.8)
b = bird("whitePeek", "Peekaboo white", "ひょっこり しろ", "빼꼼 하양",
         "A white budgie peeking up over a ledge.")
budgie(b, "white", 50, 60, 1.0, feet="none", eyes="happy")
b.shape("pop2L", BIRD_OUT, 2.4, P("M 4 74 Q 4 70 8 70 L 92 70 Q 96 70 96 74 L 96 96 Q 96 99 92 99 L 8 99 Q 4 99 4 96 Z"))
for fx in (38, 62):
    for dx in (-3, 0, 3):
        b.shape(FEET, BIRD_OUT, 1.4, ell(fx + dx, 70.5, 1.8, 2.6))
b = bird("pinkSit", "Lilac pink", "ピンク ライラック", "핑크 라일락",
         "A pink-and-lilac budgie with a violet tail, sitting sweetly.")
budgie(b, "pink", 50, 50, 0.96, eyes="happy")
b = bird("pinkBadge", "Pink badge", "ピンク バッジ", "핑크 배지",
         "A pink budgie with wings up in a round badge.")
badge(b)
budgie(b, "pink", 50, 56, 0.6, wings="up", feet="none", eyes="happy")
b = bird("greyTilt", "Little grey", "グレー", "회색",
         "A soft grey budgie with a curious head tilt.")
budgie(b, "grey", 50, 51, 0.92, rot=14)
b = bird("pied", "Pied", "パイド", "파이드",
         "A pied budgie: green with yellow patches, singing.")
budgie(b, "pied", 50, 50, 0.96, beak="open", eyes="happy")
b = bird("rainbow", "Rainbow", "レインボー", "무지개",
         "A rainbow budgie, bands of yellow, green, blue and violet, flying with sparkles.")
budgie(b, "rainbow", 50, 54, 0.78, wings="up", feet="none", eyes="happy")
with tagged(b, "fx"):
    for (u, v, r) in ((12, 14, 5), (88, 84, 4)):
        b.shape("popL", BIRD_OUT, 1.4, sparkle(u, v, r))
b = bird("pairYellowBlue", "Best buddies", "なかよし", "단짝",
         "A yellow and a sky-blue budgie snuggling cheek to cheek, a heart above.")
budgie(b, "sky", 67, 58, 0.56, rot=-12, eyes="happy")
budgie(b, "lutino", 33, 58, 0.56, rot=12, eyes="happy")
with tagged(b, "fx"):
    b.shape("pop", BIRD_OUT, 1.8, heart(50, 16, 16))
b = bird("pairGreenYellow", "Lovebirds", "ラブラブ", "러브러브",
         "A green-and-yellow budgie and a buttercup budgie snuggling, eyes closed.")
budgie(b, "buttercup", 67, 58, 0.56, rot=-12, eyes="closed")
budgie(b, "green", 33, 58, 0.56, rot=12, eyes="closed")
with tagged(b, "fx"):
    b.shape("pop2L", BIRD_OUT, 1.6, heart(44, 15, 11, -0.2))
    b.shape("popL", BIRD_OUT, 1.6, heart(58, 20, 9, 0.2))

# ---------------------------------------------------------------------------------------------------------------
# Pino pack: Pino, Pirikura's brand character, a lutino-yellow budgie with pink blush. Always the same bird.

def pino(key, en, ja, ko, about):
    return art(key, "pino", en, ja, ko, about)


def ledge(a, tone_):
    a.shape(tone_, BIRD_OUT, 2.4, P("M 4 74 Q 4 70 8 70 L 92 70 Q 96 70 96 74 L 96 96 Q 96 99 92 99 L 8 99 Q 4 99 4 96 Z"))
    for fx in (38, 62):
        for dx in (-3, 0, 3):
            a.shape(FEET, BIRD_OUT, 1.4, ell(fx + dx, 70.5, 1.8, 2.6))


def sparkles_fx(a, pts, tone_="popL"):
    with tagged(a, "fx"):
        for (u, v, r) in pts:
            a.shape(tone_, BIRD_OUT, 1.4, sparkle(u, v, r))


c = pino("pinoWave", "Pino says hi", "ピノのあいさつ", "피노 인사", "Pino waving one wing, the other folded, big shiny eyes.")
budgie(c, "lutino", 47, 54, 0.86, wings=("down", "wave"))
c = pino("pinoPeace", "Pino peace", "ピノのピース", "피노 브이", "Pino with a wing raised and its tip feathers in a V, winking.")
budgie(c, "lutino", 46, 54, 0.84, wings=("down", "peace"), eyes="wink")
c = pino("pinoHeart", "Pino loves you", "ピノのハート", "피노 하트", "Pino holding a pink heart in its beak.")
budgie(c, "lutino", 50, 50, 0.94, beak="heart")
c = pino("pinoCheer", "Pino cheers", "ピノのばんざい", "피노 만세", "Pino with both wings up in a cheer, happy eyes, sparkles.")
budgie(c, "lutino", 50, 56, 0.76, wings="up", eyes="happy", beak="open")
sparkles_fx(c, ((10, 16, 5), (90, 12, 4), (88, 80, 3.4)))
c = pino("pinoCamera", "Pino snaps", "ピノのカメラ", "피노 카메라", "Pino holding a little camera in the theme colour, ready to snap.")
budgie(c, "lutino", 50, 50, 0.94, wings="hold")
sparkles_fx(c, ((84, 22, 6),), "#FFFFFF")
c = pino("pinoSing", "Pino sings", "ピノのうた", "피노 노래", "Pino singing, beak open, music notes floating up.")
budgie(c, "lutino", 46, 54, 0.86, beak="open", eyes="happy")
note(c, 82, 24, 0.7, "pop", double=True)
note(c, 14, 20, 0.55, "pop2")
c = pino("pinoSleep", "Pino naps", "ピノのおひるね", "피노 낮잠", "Pino fluffed up, asleep on one leg, Zzz drifting.")
budgie(c, "lutino", 46, 54, 0.86, eyes="closed", feet="one", fluff=True)
zzz(c, 80, 26, 0.8)
c = pino("pinoPeek", "Peekaboo Pino", "ひょっこりピノ", "빼꼼 피노", "Pino peeking over a ledge in the theme colour.")
budgie(c, "lutino", 50, 60, 1.0, feet="none")
ledge(c, "popL")
c = pino("pinoWink", "Pino winks", "ピノのウインク", "피노 윙크", "Pino with a wink and a sparkle.")
budgie(c, "lutino", 48, 52, 0.9, eyes="wink")
sparkles_fx(c, ((86, 18, 7), (12, 26, 4.4)), "pop2L")
c = pino("pinoSurprised", "Pino wow!", "ピノわぁい", "피노 와아", "Pino delighted: big sparkly eyes, happy open beak, both wings up, a heart and sparkles.")
budgie(c, "lutino", 50, 56, 0.8, eyes="wide", beak="open", wings="up")
with tagged(c, "fx"):
    c.shape("pop", BIRD_OUT, 1.4, heart(50, 10, 12))
    for (u, v, r) in ((34, 8, 3.4), (66, 6, 4.2)):
        c.shape("popL", BIRD_OUT, 1.2, sparkle(u, v, r))

# ---------------------------------------------------------------------------------------------------------------
# Default motion per sticker (StickerMotion in StickerArt.swift). Packs default to hose / squish / bob.

MOTIONS = {
    ("vintage", "star"): "twinkle",
    ("kawaii", "onigiri"): "wobble", ("kawaii", "dango"): "wobble", ("kawaii", "sparkles"): "twinkle",
    ("kawaii", "hearts"): "pulse", ("kawaii", "bow"): "wiggle", ("kawaii", "star"): "twinkle",
    ("kawaii", "ghost"): "float", ("kawaii", "cloud"): "float",
}
# ---------------------------------------------------------------------------------------------------------------
# Bears pack: a chubby caramel kawaii bear who loves music. One round head-and-body shape, small round ears with
# cream insides, dot eyes, pink blush, a little ω mouth, cream paw pads with toe beans, and periwinkle headphones.

BEAR = "#CF9259"
BEAR_DARK = "#B97C45"
CREAM = "#FCE8CC"
PHONES = "#B3C4F6"
PHONES_DARK = "#8EA4E8"
BO = "#4A3540"
BEAR_NOTE = "#6C8CF0"
MIC = "#8FA6F2"


def limb(q, d, w=8.6, colour=None):
    q.line(BO, w + 4.4, d)
    q.line(colour or BEAR, w, d)


def paw(q, x, y, r=5.4, colour=None):
    q.shape(colour or BEAR, BO, 2.2, ell(x, y, r, r))


# Arm ends per pose for the right arm (the left mirrors): control point and paw position, from the shoulder (73, 60).
ARMS = {
    "rest": ((78, 70), (70, 76)),
    "up": ((84, 46), (88, 28)),
    "out": ((84, 58), (92, 54)),
    "hip": ((90, 66), (76, 78)),
    "front": ((74, 74), (60, 72)),
    "mic": ((76, 74), (60, 63)),
    "high": ((80, 44), (82, 26)),
    "strum": ((76, 76), (62, 76)),
    "neck": ((86, 50), (84, 40)),
    "kneadUp": ((76, 70), (61, 74)),
    "kneadDown": ((76, 78), (61, 82)),
    "wave": ((88, 50), (86, 30)),
    "waveBent": ((90, 46), (92, 32)),
    "face": ((74, 54), (62, 47)),
}


def bear(a, x=50, y=50, s=1.0, rot=0.0, flip=False, eyes="open", mouth="w", arms=("rest", "rest"), legs="sit",
         phones=False, alt_arms=None):
    q = Place(a, x, y, s, rot, flip)
    body = P("M 23 46 C 20 24 34 13 50 13 C 66 13 80 24 77 46 C 86 58 86 84 70 90 C 61 94 39 94 30 90 C 14 84 14 58 23 46 Z")
    # ears
    for side in (-1, 1):
        ex = 50 + side * 21
        q.shape(BEAR, BO, 2.4, ell(ex, 19, 8.6, 8.2))
        q.fill(CREAM, ell(ex, 19.6, 4.8, 4.6))
    # standing legs go behind the body
    if legs in ("stand", "step"):
        for side in (-1, 1):
            end = (50 + side * 13, 98) if not (legs == "step" and side == 1) else (80, 94)
            limb(q, P("M", 50 + side * 12, 84, "L", *end), 10)
            q.shape(BEAR, BO, 2.2, ell(end[0] + side * 1.4, end[1], 7.4, 4.8))
            q.fill(CREAM, ell(end[0] + side * 1.4, end[1] + 0.8, 4, 2.6))
            for dx in (-3, 0, 3):
                q.fill(CREAM, ell(end[0] + side * 1.4 + dx, end[1] - 2.6, 1.1, 0.9))
    q.shape(BEAR, BO, 2.6, body)
    q.fill(CREAM, ell(50, 72, 15, 13))
    q.line(BO, 2.6, body)

    def draw_arm(side, pose):
        sx = lambda v: 50 + side * (v - 50)
        (cx, cy), (px, py) = ARMS[pose]
        limb(q, P("M", sx(73), 60, "Q", sx(cx), cy, sx(px), py))
        paw(q, sx(px), py)

    poses = list(arms)
    for k, side in enumerate((-1, 1)):
        if alt_arms and alt_arms[k] != poses[k]:
            with tagged(a, "!alt"):
                draw_arm(side, poses[k])
            with tagged(a, "alt"):
                draw_arm(side, alt_arms[k])
        else:
            draw_arm(side, poses[k])
    # sitting feet: soles to the front, cream pads and toe beans
    if legs == "sit":
        for side in (-1, 1):
            fx = 50 + side * 15
            q.shape(BEAR, BO, 2.4, ell(fx, 88, 9.4, 7.4))
            q.fill(CREAM, ell(fx, 89.6, 5, 4))
            for dx in (-4, 0, 4):
                q.fill(CREAM, ell(fx + dx, 83.4 - (0 if dx else 0.8), 1.5, 1.4))
    # face
    for k, ex in enumerate((39, 61)):
        if eyes == "closed" or (eyes == "wink" and k == 1):
            q.line(BO, 2.2, P("M", ex - 3.2, 39, "Q", ex, 42.4, ex + 3.2, 39))
        elif eyes == "happy":
            q.line(BO, 2.2, P("M", ex - 3.2, 41, "Q", ex, 36.4, ex + 3.2, 41))
        else:
            with tagged(a, "!blink"):
                q.fill(BO, ell(ex, 39.6, 2.9, 3.4))
                q.fill("#FFFFFF", ell(ex + 1, 38.2, 1.1, 1.1))
            with tagged(a, "blink"):
                q.line(BO, 2.2, P("M", ex - 3.2, 39.6, "Q", ex, 42.6, ex + 3.2, 39.6))
    for bx in (30.5, 69.5):
        q.fill("#FF9DBBA8", ell(bx, 46.5, 4.6, 2.8))
    q.fill(BO, ell(50, 44.4, 2.6, 1.9))
    if mouth == "w":
        q.line(BO, 1.8, P("M 46.4 48.2 Q 48.2 51 50 48.8 Q 51.8 51 53.6 48.2"))
    elif mouth == "open":
        q.line(BO, 1.6, P("M 50 46.2 L 50 47.6"))
        q.shape("#7A3346", BO, 1.6, P("M 45.6 48.2 Q 50 47.2 54.4 48.2 Q 54 55 50 55.4 Q 46 55 45.6 48.2 Z"))
        q.fill("#FF8FB0", ell(50, 53, 2.4, 1.5))
    elif mouth == "o":
        q.shape("#7A3346", BO, 1.4, ell(50, 50.6, 2, 2.4))
    if phones:
        q.line(BO, 8, P("M 25 40 Q 22 4 50 4 Q 78 4 75 40"))
        q.line(PHONES, 4.4, P("M 25 40 Q 22 4 50 4 Q 78 4 75 40"))
        for side in (-1, 1):
            cx = 50 + side * 27
            q.shape(PHONES, BO, 2.4, ell(cx, 40, 6.4, 9.4))
            q.shape(PHONES_DARK, "-", 0, ell(cx + side * 1.6, 40, 3, 6))
    return q


def bnote(a, x, y, s=0.6, tone_=None, double=False):
    """The pack's notes are all the same periwinkle blue."""
    note(a, x, y, s, BEAR_NOTE, double)


def dashes(q, a, sides=(-1, 1)):  # -1 draws the right side, 1 the left
    """Short blue excitement dashes beside the head (they flicker)."""
    with tagged(a, "!alt"):
        for side in sides:
            sx = lambda v: 50 + side * (v - 50)
            for (x1, y1, x2, y2) in ((17, 26, 11, 21), (14, 36, 6, 35), (16, 46, 9, 50)):
                q.line(BEAR_NOTE, 2.4, P("M", sx(x1), y1, "L", sx(x2), y2))


def bhearts(a, pts):
    with tagged(a, "fx"):
        for (u, v, w, t) in pts:
            a.shape(t, BO, 1.4, heart(u, v, w))


def bsparkles(a, pts):
    with tagged(a, "fx"):
        for (u, v, r, t) in pts:
            a.shape(t, BO, 1.2, sparkle(u, v, r))


def mic(q, x, y, rot=-30):
    m = Place(q.a, 0, 0, 1)
    d1 = rot_about(P("M", x - 1.8, y, "L", x + 1.8, y, "L", x + 1.2, y + 13, "L", x - 1.2, y + 13, "Z"), x, y, rot)
    q.shape(MIC, BO, 1.6, d1)
    hx, hy = (float(v) for v in rot_about(P("M", x, y - 3.6), x, y, rot).split()[1:3])
    q.shape("#55505F", BO, 1.8, ell(hx, hy, 4.6, 4.6))
    q.line("#8A8496", 0.9, P("M", hx - 3.4, hy - 1.2, "L", hx + 3.4, hy - 1.2, "M", hx - 3.6, hy + 1.2, "L", hx + 3.6, hy + 1.2))
    q.line("#8A8496", 0.9, P("M", hx - 1.2, hy - 3.4, "L", hx - 1.2, hy + 3.4, "M", hx + 1.2, hy - 3.4, "L", hx + 1.2, hy + 3.4))
    q.fill("#FFFFFF70", ell(hx - 1.6, hy - 1.8, 1.2, 0.9))


def bearpack(key, en, ja, ko, about):
    return art(key, "bears", en, ja, ko, about)


# 1 the reference pose: sitting with headphones
b = bearpack("bearPhones", "Headphone bear", "ヘッドホンくま", "헤드폰 곰", "The caramel bear sitting with periwinkle headphones, ω mouth, notes floating.")
bear(b, 50, 54, 0.86, phones=True)
bnote(b, 86, 18, 0.6, "pop", True)
bnote(b, 12, 26, 0.45, "pop2")
# 2 singing into a mic
b = bearpack("bearSing", "Bear sings", "うたうくま", "노래하는 곰",
             "The headline pose: the bear standing, happy ^ ^ eyes, singing wide open into a blue mic held to its "
             "mouth, the other arm up and waving, blue notes and excitement dashes around its head.")
q = bear(b, 50, 54, 0.8, eyes="happy", mouth="open", arms=("up", "mic"), legs="stand", alt_arms=("high", "mic"))
mic(q, 58, 59, -38)
paw(q, 60, 64)
dashes(q, b, (-1,))
bnote(b, 90, 14, 0.6, None, True)
bnote(b, 88, 60, 0.45)
bnote(b, 10, 72, 0.42)
# 3 duet
b = bearpack("bearDuet", "Bear duet", "くまのデュエット", "곰 듀엣", "Two bears singing a duet, one with a mic, one with headphones, hearts and notes above.")
q = bear(b, 70, 60, 0.58, eyes="happy", mouth="open", arms=("mic", "rest"), flip=False, phones=True)
q2 = bear(b, 30, 60, 0.58, eyes="closed", mouth="open", arms=("rest", "mic"))
mic(q2, 60, 60, -20)
bnote(b, 50, 12, 0.55, "pop", True)
bhearts(b, ((20, 16, 9, "popL"), (82, 14, 7, "pop2L")))
# 4 dancing, arms up
b = bearpack("bearArmsUp", "Dance party", "おどるくま", "춤추는 곰", "The bear standing and dancing with both arms up, then waving them side to side.")
q = bear(b, 50, 56, 0.8, eyes="happy", mouth="open", arms=("up", "up"), legs="stand", alt_arms=("out", "high"))
dashes(q, b)
bsparkles(b, ((12, 70, 5, "pop2L"), (88, 74, 4, "popL")))
# 5 spin
b = bearpack("bearSpin", "Spin move", "くるくるくま", "빙글빙글 곰", "The bear spinning on one foot with arms out, swirl lines around it.")
bear(b, 50, 54, 0.8, eyes="closed", mouth="w", arms=("out", "out"), legs="stand")
with tagged(b, "fx"):
    b.line(PHONES_DARK, 2.2, P("M 8 82 Q 2 60 14 52"))
    b.line(PHONES_DARK, 2.2, P("M 92 82 Q 98 60 86 52"))
# 6 side-step
b = bearpack("bearStep", "Side-step", "ステップくま", "스텝 곰", "The bear stepping out to the side, one arm up, one on the hip.")
q = bear(b, 46, 54, 0.8, eyes="wink", mouth="open", arms=("hip", "up"), legs="step", alt_arms=("hip", "out"))
dashes(q, b)
bnote(b, 14, 18, 0.5, "pop")
# 7 hip sway
b = bearpack("bearSway", "Hip sway", "ゆらゆらくま", "흔들흔들 곰", "The bear with both paws on its hips, swaying, eyes closed and smiling.")
bear(b, 50, 54, 0.8, eyes="closed", mouth="w", arms=("hip", "hip"), legs="stand")
bnote(b, 84, 18, 0.5, "pop2")
# 8 guitar
b = bearpack("bearGuitar", "Guitar bear", "ギターくま", "기타 곰", "The bear strumming a pop-coloured guitar, headphones off, singing along.")
q = bear(b, 50, 54, 0.86, eyes="happy", mouth="open", arms=("strum", "neck"))
gneck = P("M 62 70 L 88 34")
q.line(BO, 6.4, gneck)
q.line("#E8B27A", 3.4, gneck)
q.shape("#E8B27A", BO, 1.8, P("M 85 30 L 92 26 L 95 31 L 89 36 Z"))
q.shape("pop", BO, 2.4, P("M 30 72 Q 30 60 42 62 Q 50 58 56 64 Q 66 66 62 78 Q 60 88 46 86 Q 30 86 30 72 Z"))
q.shape("#4A3540", "-", 0, ell(47, 73, 4.6, 4.6))
q.line("#FFFFFF", 1, P("M 44 74 L 86 33"))
paw(q, 38, 76)
paw(q, 84, 40)
bnote(b, 14, 18, 0.55, "pop2", True)
# 9 ukulele
b = bearpack("bearUke", "Ukulele bear", "ウクレレくま", "우쿨렐레 곰", "The bear picking a little wooden ukulele, humming with eyes closed.")
q = bear(b, 50, 54, 0.86, eyes="closed", mouth="w", arms=("strum", "neck"), phones=True)
uneck = P("M 58 72 L 84 44")
q.line(BO, 5.4, uneck)
q.line("#C98F57", 2.8, uneck)
q.shape("#F2C38E", BO, 2.2, P("M 36 74 Q 36 66 44 67 Q 50 64 54 69 Q 62 70 60 78 Q 58 85 48 84 Q 36 84 36 74 Z"))
q.fill("#4A3540", ell(48, 75, 2.8, 2.8))
paw(q, 40, 77)
paw(q, 84, 42)
bnote(b, 86, 20, 0.5, "pop")
# 10 tambourine
b = bearpack("bearTambourine", "Tambourine", "タンバリンくま", "탬버린 곰", "The bear shaking a tambourine up high, the other paw on its hip.")
q = bear(b, 46, 54, 0.84, eyes="happy", mouth="open", arms=("hip", "high"), alt_arms=("hip", "up"))
dashes(q, b)
with tagged(b, "!alt"):
    q.shape("#FFE29A", BO, 2.4, ell(83, 22, 10, 10))
    q.shape("#FFFFFF", BO, 1.6, ell(83, 22, 6.6, 6.6))
    for k in range(6):
        t = k * math.pi / 3
        q.shape("#D9D6E4", BO, 1, ell(83 + 8.4 * math.cos(t), 22 + 8.4 * math.sin(t), 1.8, 1.8))
    paw(q, 82, 26)
with tagged(b, "alt"):
    q.shape("#FFE29A", BO, 2.4, ell(88, 25, 10, 10))
    q.shape("#FFFFFF", BO, 1.6, ell(88, 25, 6.6, 6.6))
    for k in range(6):
        t = k * math.pi / 3 + 0.4
        q.shape("#D9D6E4", BO, 1, ell(88 + 8.4 * math.cos(t), 25 + 8.4 * math.sin(t), 1.8, 1.8))
    paw(q, 88, 28)
bsparkles(b, ((94, 8, 4, "popL"), (70, 6, 3, "pop2L")))
# 11 DJ
b = bearpack("bearDJ", "DJ bear", "DJくま", "DJ 곰", "The bear in headphones at the turntables, one paw scratching a record, one paw up.")
q = bear(b, 50, 46, 0.78, eyes="wink", mouth="open", arms=("front", "up"), phones=True, alt_arms=("front", "out"))
q.shape("#6F6A86", BO, 2.6, P("M 4 74 Q 4 70 8 70 L 92 70 Q 96 70 96 74 L 96 94 Q 96 98 92 98 L 8 98 Q 4 98 4 94 Z"))
q.line("#8C88A3", 1.6, P("M 8 92 L 92 92"))
for cx in (28, 72):
    q.shape("#2E2A36", BO, 1.8, ell(cx, 80, 15, 6.4))
    q.line("#4D4860", 1, ell(cx, 80, 10, 4.2))
    q.fill("pop", ell(cx, 80, 3.2, 1.4))
paw(q, 34, 78)
bnote(b, 12, 14, 0.5, "pop", True)
# 12 karaoke
b = bearpack("bearKaraoke", "Karaoke bear", "カラオケくま", "노래방 곰", "The bear singing from a lyric card held in both paws, with little notes on the card.")
q = bear(b, 50, 52, 0.86, eyes="open", mouth="open", arms=("front", "front"))
q.shape("#FFFFFF", BO, 2.2, P("M 30 62 L 70 62 Q 72 62 72 64 L 72 84 Q 72 86 70 86 L 30 86 Q 28 86 28 84 L 28 64 Q 28 62 30 62 Z"))
for yy in (68, 74, 80):
    q.line("#C9C3D6", 1.6, P("M 34", yy, "L", 60, yy))
q.fill("pop", ell(64.6, 74, 1.6, 1.3))
q.line("pop", 1, P("M 66 74 L 66 70"))
paw(q, 28, 74)
paw(q, 72, 74)
bnote(b, 86, 18, 0.55, "pop2", True)
# 13 humming
b = bearpack("bearHum", "Humming", "ハミングくま", "흥얼흥얼 곰", "The bear humming along in its headphones, eyes closed, tiny notes drifting.")
bear(b, 50, 54, 0.86, eyes="closed", mouth="w", arms=("front", "front"), phones=True)
bnote(b, 84, 22, 0.42, "pop2")
bnote(b, 14, 30, 0.38, "pop")
# 14 sleepy
b = bearpack("bearSleepy", "Sleepy tunes", "ねむねむくま", "졸린 곰", "The bear dozing off with its headphones on, Zzz and a small note.")
bear(b, 48, 54, 0.86, eyes="closed", mouth="o", phones=True)
zzz(b, 80, 22, 0.8)
# 15 glow sticks
b = bearpack("bearGlow", "Glow-stick fan", "ペンライトくま", "응원봉 곰", "The bear cheering at a concert with a glow stick in each paw, waving them.")
q = bear(b, 50, 56, 0.8, eyes="happy", mouth="open", arms=("high", "high"), alt_arms=("up", "up"))
dashes(q, b)
for tag, tip in (("!alt", (82, 26)), ("alt", (88, 28))):
    with tagged(b, tag):
        for side, tone_ in ((-1, "pop"), (1, "pop2")):
            sx = lambda v: 50 + side * (v - 50)
            stick = P("M", sx(tip[0]), tip[1], "L", sx(tip[0] + 6), tip[1] - 20)
            q.line(tone_ + "L", 9, stick)
            q.line(BO, 5.6, stick)
            q.line(tone_, 3.2, stick)
            paw(q, sx(tip[0]), tip[1])
bhearts(b, ((50, 8, 9, "popL"),))
# 16 bear and Pino
b = bearpack("bearPino", "Bear and Pino", "くまとピノ", "곰과 피노", "The bear and Pino singing together: Pino the yellow budgie perched on the bear's head.")
bear(b, 50, 62, 0.74, eyes="happy", mouth="open", arms=("rest", "up"))
budgie(b, "lutino", 50, 20, 0.3, beak="open", eyes="happy")
bnote(b, 84, 16, 0.5, "pop", True)
bnote(b, 14, 24, 0.42, "pop2")
# 17 love
b = bearpack("bearLove", "Love song", "ラブソングくま", "러브송 곰", "The bear hugging a big heart, singing a love song, hearts floating up.")
q = bear(b, 50, 54, 0.86, eyes="closed", mouth="open", arms=("front", "front"))
q.shape("pop", BO, 2.4, heart(50, 74, 24))
q.fill("#FFFFFF90", ell(43, 69, 2.6, 1.6))
paw(q, 37, 70)
paw(q, 63, 70)
bhearts(b, ((84, 16, 10, "popL"), (14, 22, 7, "pop2L")))

# 18 dosa
b = bearpack("bearDosa", "Dosa time", "ドーサくま", "도사 곰",
             "The bear delighted over a long golden crispy dosa on a banana leaf, tearing off a piece, with little bowls "
             "of coconut chutney and sambar.")
q = bear(b, 50, 46, 0.78, eyes="happy", mouth="open", arms=("front", "mic"))
leafd = P("M 2 84 Q 2 70 20 70 L 80 70 Q 98 70 98 84 Q 98 98 80 98 L 20 98 Q 2 98 2 84 Z")
b.shape("#7CC46A", BO, 2.4, leafd)
b.line("#5FA84E", 1.6, P("M 6 84 L 94 84"))
for xx in (20, 36, 52, 68, 84):
    b.line("#5FA84E", 1, P("M", xx, 84, "L", xx - 6, 74, "M", xx, 84, "L", xx - 6, 94))
dosa = rot_about(P("M 14 78 Q 14 72 20 72 L 76 72 Q 84 74 84 80 Q 84 86 76 88 L 20 88 Q 14 88 14 82 Z"), 50, 80, -6)
b.shape("#EDB04E", BO, 2.2, dosa)
for xx in (26, 38, 50, 62, 72):
    b.line("#D48F2E", 1.2, rot_about(P("M", xx, 75, "Q", xx + 3, 80, xx, 85), 50, 80, -6))
b.fill("#F6CB76", rot_about(ell(48, 76, 22, 1.6), 50, 80, -6))
for (cx, tone_, rim) in ((20, "#F7F2E4", "#E8DFC8"), (82, "#E5703E", "#C9572B")):
    b.shape("#D9D3E6", BO, 2, ell(cx, 93, 9, 4.6))
    b.shape(tone_, BO, 1.4, ell(cx, 91.6, 7, 3))
    b.fill(rim, ell(cx + 2, 91.4, 1.4, 0.8))
with tagged(b, "!alt"):
    q.shape("#EDB04E", BO, 1.8, P("M 54 56 Q 60 48 68 50 Q 66 58 60 62 Z"))
with tagged(b, "alt"):
    q.shape("#EDB04E", BO, 1.8, P("M 53 53 Q 59 45 67 47 Q 65 55 59 59 Z"))
paw(q, 60, 63)
with tagged(b, "fx"):
    b.line("#D9D3E6", 2.2, P("M 30 62 Q 26 56 30 50 Q 34 44 30 38"))
    b.line("#D9D3E6", 2.2, P("M 74 62 Q 70 56 74 50"))
bhearts(b, ((88, 16, 9, "popL"),))

MOTIONS.update({
    ("bears", "bearDosa"): "bounce",
    ("bears", "bearArmsUp"): "bounce", ("bears", "bearSpin"): "spin", ("bears", "bearStep"): "wiggle",
    ("bears", "bearSway"): "wobble", ("bears", "bearSleepy"): "breathe", ("bears", "bearHum"): "float",
    ("bears", "bearGlow"): "bounce", ("bears", "bearDJ"): "bob", ("bears", "bearLove"): "pulse",
    ("bears", "bearTambourine"): "hose", ("bears", "bearDuet"): "bob",
})

# ---------------------------------------------------------------------------------------------------------------
# Cats pack: a chubby original kawaii cat in five coats, the same style as the bears: pointed ears with pink insides,
# dot eyes, blush, a pink nose, ω mouth, whiskers, pink toe beans and a curly tail.

CAT_COATS = {
    "cream":  dict(body="#FBE5C2", belly="#FFF7EA", inner="#FFC9D9", stripes=None, patches=None, ink=BO, eye=None),
    "orange": dict(body="#F6B26B", belly="#FFF1DC", inner="#FFC2CF", stripes="#DD8638", patches=None, ink=BO, eye=None),
    "grey":   dict(body="#B9BECA", belly="#F0F1F6", inner="#FFC9D9", stripes="#9CA2B2", patches=None, ink=BO, eye=None),
    "black":  dict(body="#3F3A47", belly="#FFFFFF", inner="#E58FAE", stripes=None, patches=None, ink="#F6EAF2", eye="#FFD866"),
    "calico": dict(body="#FFFFFF", belly="#FFFFFF", inner="#FFC9D9", stripes=None,
                   patches=[("#F6B26B", "M 50 8 L 92 8 L 92 40 Q 74 44 62 34 Q 54 26 50 8 Z"),
                            ("#4A4450", "M 4 64 Q 18 56 30 66 Q 34 80 20 86 Q 6 84 4 64 Z"),
                            ("#F6B26B", "M 70 78 Q 80 70 92 76 L 92 96 Q 80 98 70 78 Z")],
                   ink=BO, eye=None),
}
CAT_PAD = "#FFB3C7"


def cat(a, coat, x=50, y=50, s=1.0, rot=0.0, flip=False, eyes="open", mouth="w", arms=("rest", "rest"), legs="sit",
        phones=False, alt_arms=None, tail=True, shape="sit"):
    c = CAT_COATS[coat]
    q = Place(a, x, y, s, rot, flip)
    dy = 12 if shape == "loaf" else 0
    O = BO
    if tail:
        t = P("M 72 84 Q 94 84 92 62 Q 91 52 84 54")
        q.line(O, 12, t)
        q.line(c["body"], 7.6, t)
        if c["stripes"]:
            for (u, v) in ((88, 74), (92, 64)):
                q.line(c["stripes"], 2.2, P("M", u - 3, v - 2, "L", u + 3, v + 1))
    # ears
    for side in (-1, 1):
        sx = lambda v: 50 + side * (v - 50)
        q.shape(c["body"], O, 2.4, P("M", sx(23), 34 + dy, "Q", sx(21), 13 + dy, sx(26), 7 + dy, "Q", sx(31), 5 + dy, sx(44), 18 + dy, "Z"))
        q.fill(c["inner"], P("M", sx(27), 28 + dy, "Q", sx(26), 16 + dy, sx(28), 12 + dy, "Q", sx(31), 11 + dy, sx(38), 19 + dy, "Z"))
    if legs in ("stand", "step"):
        for side in (-1, 1):
            end = (50 + side * 13, 98) if not (legs == "step" and side == 1) else (80, 94)
            limb(q, P("M", 50 + side * 12, 84, "L", *end), 10, c["body"])
            q.shape(c["body"], O, 2.2, ell(end[0] + side * 1.4, end[1], 7.4, 4.8))
            q.fill(CAT_PAD, ell(end[0] + side * 1.4, end[1] + 0.8, 3.6, 2.4))
    if shape == "loaf":
        body = P("M 13 70 C 13 44 30 26 50 26 C 70 26 87 44 87 70 C 87 86 74 92 50 92 C 26 92 13 86 13 70 Z")
    else:
        body = P("M 22 46 C 20 24 34 15 50 15 C 66 15 80 24 78 46 C 86 58 84 84 70 90 C 61 94 39 94 30 90 C 16 84 14 58 22 46 Z")
    q.shape(c["body"], O, 2.6, body)
    if c["patches"]:
        for tone_, d in c["patches"]:
            q.shape(tone_, "-", 0, d, atop=True)
    if c["stripes"]:
        for (x1, y1, x2, y2) in ((10, 60, 22, 62), (10, 68, 21, 70), (10, 76, 22, 77)):
            for side in (-1, 1):
                sx = lambda v: 50 + side * (v - 50)
                q.shape("-", c["stripes"], 2.6, P("M", sx(x1), y1 + dy, "L", sx(x2), y2 + dy), atop=True)
        for dx in (-5, 0, 5):
            q.line(c["stripes"], 2.2, P("M", 50 + dx, 20 + dy, "L", 50 + dx * 0.8, 26 + dy))
    if shape != "loaf":
        q.fill(c["belly"], ell(50, 73, 14, 12.5) if coat != "black" else ell(50, 70, 13, 15))
    q.line(O, 2.6, body)

    def draw_arm(side, pose):
        if pose == "none":
            return
        sx = lambda v: 50 + side * (v - 50)
        (cx, cy), (px, py) = ARMS[pose]
        limb(q, P("M", sx(73), 60, "Q", sx(cx), cy, sx(px), py), colour=c["body"])
        paw(q, sx(px), py, colour=c["body"])

    for k, side in enumerate((-1, 1)):
        if alt_arms and alt_arms[k] != arms[k]:
            with tagged(a, "!alt"):
                draw_arm(side, arms[k])
            with tagged(a, "alt"):
                draw_arm(side, alt_arms[k])
        else:
            draw_arm(side, arms[k])
    if legs == "sit" and shape != "loaf":
        for side in (-1, 1):
            fx = 50 + side * 15
            q.shape(c["body"], O, 2.4, ell(fx, 88, 8.8, 7))
            q.fill(CAT_PAD, ell(fx, 89.6, 4.4, 3.4))
            for ddx in (-3.6, 0, 3.6):
                q.fill(CAT_PAD, ell(fx + ddx, 84 - (0 if ddx else 0.7), 1.3, 1.2))
    if shape == "loaf":
        for side in (-1, 1):
            q.shape(c["body"], O, 2.2, ell(50 + side * 11, 89, 7, 4.6))
    # face
    ink = c["ink"]
    fy = 41 + dy
    for k, ex in enumerate((39, 61)):
        if eyes == "closed" or (eyes == "wink" and k == 1):
            q.line(ink, 2.2, P("M", ex - 3.2, fy, "Q", ex, fy + 3.4, ex + 3.2, fy))
        elif eyes == "happy":
            q.line(ink, 2.2, P("M", ex - 3.2, fy + 1.6, "Q", ex, fy - 3, ex + 3.2, fy + 1.6))
        else:
            with tagged(a, "!blink"):
                if c["eye"]:
                    q.shape(c["eye"], O, 1.2, ell(ex, fy, 3.6, 4))
                    q.fill(O, ell(ex, fy + 0.3, 2.6, 3))
                else:
                    q.fill(O, ell(ex, fy, 2.9, 3.4))
                q.fill("#FFFFFF", ell(ex + 1, fy - 1.4, 1.1, 1.1))
            with tagged(a, "blink"):
                q.line(ink, 2.2, P("M", ex - 3.2, fy, "Q", ex, fy + 3, ex + 3.2, fy))
    for bx in (30.5, 69.5):
        q.fill("#FF9DBBA8", ell(bx, fy + 7, 4.4, 2.6))
    q.fill("#F58FAE", P("M", 47.8, fy + 4, "L", 52.2, fy + 4, "L", 50, fy + 6.4, "Z"))
    my = fy + 7
    if mouth == "w":
        q.line(ink, 1.8, P("M", 46.4, my, "Q", 48.2, my + 2.8, 50, my + 0.6, "Q", 51.8, my + 2.8, 53.6, my))
    elif mouth == "open":
        q.shape("#7A3346", O, 1.6, P("M", 45.8, my, "Q", 50, my - 0.8, 54.2, my, "Q", 53.8, my + 6.6, 50, my + 7, "Q", 46.2, my + 6.6, 45.8, my, "Z"))
        q.fill("#FF8FB0", ell(50, my + 4.8, 2.2, 1.4))
    for side in (-1, 1):
        sx = lambda v: 50 + side * (v - 50)
        q.line(ink, 1.3, P("M", sx(28), fy + 5, "L", sx(15), fy + 3))
        q.line(ink, 1.3, P("M", sx(28), fy + 8, "L", sx(16), fy + 10))
    if phones:
        q.line(O, 8, P("M", 25, fy - 1, "Q", 22, 8, 50, 8, "Q", 78, 8, 75, fy - 1))
        q.line(PHONES, 4.4, P("M", 25, fy - 1, "Q", 22, 8, 50, 8, "Q", 78, 8, 75, fy - 1))
        for side in (-1, 1):
            cx = 50 + side * 27
            q.shape(PHONES, O, 2.4, ell(cx, fy, 6.4, 9.4))
            q.shape(PHONES_DARK, "-", 0, ell(cx + side * 1.6, fy, 3, 6))
    return q


def catpack(key, en, ja, ko, about):
    return art(key, "cats", en, ja, ko, about)


def butterfly(a, x, y, s=1.0):
    with tagged(a, "fx"):
        q = Place(a, x, y, s)
        for side in (-1, 1):
            sx = lambda v: 50 + side * (v - 50)
            q.shape("popL", BO, 1.8, P("M 50 50 Q", sx(62), 30, sx(70), 40, "Q", sx(72), 52, 50, 52, "Z"))
            q.shape("pop2L", BO, 1.8, P("M 50 52 Q", sx(66), 56, sx(62), 66, "Q", sx(54), 66, 50, 54, "Z"))
        q.shape(BO, BO, 1, ell(50, 52, 1.6, 6))
        q.line(BO, 1.2, P("M 49 46 Q 46 40 44 39 M 51 46 Q 54 40 56 39"))


k = catpack("catSit", "Cream cat", "クリームねこ", "크림 고양이", "The cream cat sitting neatly, tail curled, a little ω smile.")
cat(k, "cream", 48, 52, 0.86)
k = catpack("catLoaf", "Cat loaf", "ねこパン", "식빵 고양이", "An orange tabby folded into a loaf, paws tucked, eyes closed.")
cat(k, "orange", 50, 50, 0.9, eyes="closed", shape="loaf", arms=("none", "none"), legs="none", tail=False)
k = catpack("catStretch", "Big stretch", "のびのびねこ", "기지개 고양이", "A grey cat standing tall in a big stretch, paws up, yawning.")
cat(k, "grey", 50, 56, 0.8, eyes="closed", mouth="open", arms=("high", "high"), legs="stand")
k = catpack("catKnead", "Kneading", "ふみふみねこ", "꾹꾹이 고양이", "A calico cat kneading a soft cushion, paws taking turns, eyes happy.")
cat(k, "calico", 50, 48, 0.82, eyes="happy", arms=("kneadUp", "kneadDown"), alt_arms=("kneadDown", "kneadUp"), legs="none")
k.shape("popL", BO, 2.4, P("M 10 84 Q 10 74 22 74 L 78 74 Q 90 74 90 84 Q 90 96 78 96 L 22 96 Q 10 96 10 84 Z"))
for (u, v) in ((40, 77), (60, 77)):
    k.shape("#FFFFFF80", "-", 0, ell(u, v + 6, 5, 2))
k = catpack("catYarn", "Yarn play", "けいとであそぶねこ", "털실 고양이", "An orange tabby batting a ball of yarn in the theme colour.")
q = cat(k, "orange", 42, 52, 0.82, eyes="open", mouth="open", arms=("rest", "front"), alt_arms=("rest", "out"))
k.shape("popL", BO, 2.4, ell(80, 82, 12, 12))
for d in ("M 70 76 Q 80 72 90 80", "M 70 84 Q 80 80 91 88", "M 76 71 Q 74 82 78 93"):
    k.line("pop", 1.4, d)
k.line("pop", 1.6, P("M 70 88 Q 58 96 46 94 Q 34 92 30 98"))
k = catpack("catButterfly", "Butterfly chase", "ちょうちょとねこ", "나비 고양이", "A cream cat standing up, reaching for a fluttering butterfly.")
cat(k, "cream", 44, 58, 0.78, eyes="open", mouth="open", arms=("rest", "high"), legs="stand", alt_arms=("rest", "up"))
butterfly(k, 80, 14, 0.4)
k = catpack("catSleep", "Cat nap", "おひるねねこ", "낮잠 고양이", "A grey tabby asleep as a round loaf, tail wrapped in front, Zzz.")
q = cat(k, "grey", 46, 54, 0.88, eyes="closed", shape="loaf", arms=("none", "none"), legs="none", tail=False)
t = P("M 18 90 Q 40 100 70 94 Q 84 90 80 82")
q.line(BO, 12, t)
q.line("#B9BECA", 7.6, t)
zzz(k, 80, 22, 0.8)
k = catpack("catBox", "Box cat", "はこいりねこ", "상자 고양이", "An orange tabby sitting snug in a cardboard box, paws over the edge.")
q = cat(k, "orange", 50, 50, 0.86, arms=("none", "none"), legs="none")
q.shape("#E2B07A", BO, 2.4, P("M 14 66 L 86 66 L 84 98 L 16 98 Z"))
q.shape("#D39A5E", BO, 2, P("M 14 66 L 4 58 L 22 56 L 30 66 Z"))
q.shape("#D39A5E", BO, 2, P("M 86 66 L 96 58 L 78 56 L 70 66 Z"))
q.line("#C08850", 2, P("M 40 74 L 60 74"))
for px in (40, 60):
    paw(q, px, 66, 5.2, "#F6B26B")
k = catpack("catPeek", "Peekaboo cat", "ひょっこりねこ", "빼꼼 고양이", "A black cat with a white chest and golden eyes peeking over a ledge.")
cat(k, "black", 50, 60, 1.0, arms=("none", "none"), legs="none", tail=False)
ledge(k, "popL")
k = catpack("catWave", "Hi there", "やあねこ", "안녕 고양이", "A cream cat waving one paw hello.")
cat(k, "cream", 46, 52, 0.84, eyes="happy", mouth="open", arms=("rest", "wave"), alt_arms=("rest", "waveBent"))
k = catpack("catLucky", "Lucky cat", "まねきねこ", "행운 고양이",
            "An original beckoning lucky cat: calico, red collar with a gold bell, one paw raised and beckoning, holding a gold coin.")
q = cat(k, "calico", 50, 54, 0.84, eyes="happy", arms=("front", "wave"), alt_arms=("front", "waveBent"))
q.line(BO, 6.4, P("M 30 57 Q 50 66 70 57"))
q.line("#E0505E", 3.6, P("M 30 57 Q 50 66 70 57"))
q.shape("#FFD24A", BO, 1.6, ell(50, 64, 3.6, 3.6))
q.line(BO, 1, P("M 50 64.6 L 50 67.4"))
q.shape("#FFD24A", BO, 2.2, ell(36, 75, 8, 11))
q.line("#D9A520", 1.4, P("M 32 70 L 40 70 M 32 75 L 40 75 M 32 80 L 40 80"))
paw(q, 40, 72, 5, "#FFFFFF")
bsparkles(k, ((12, 18, 4, "#FFD24A"), (90, 76, 3.4, "#FFD24A")))
k = catpack("catFish", "Fish feast", "おさかなねこ", "생선 고양이", "A black cat with golden eyes proudly holding a fish.")
q = cat(k, "black", 50, 52, 0.86, eyes="open", mouth="open", arms=("front", "front"))
q.shape("#8EC5F2", BO, 2.2, P("M 26 72 Q 40 62 58 70 L 72 62 L 70 78 L 58 74 Q 40 82 26 72 Z"))
q.fill(BO, ell(32, 70.6, 1.4, 1.4))
q.line("#5E9FD8", 1.4, P("M 44 68 Q 46 72 44 76 M 50 68 Q 52 72 50 76"))
paw(q, 40, 72, 5.2, "#3F3A47")
paw(q, 60, 72, 5.2, "#3F3A47")
k = catpack("catHeart", "Cat love", "ハートのねこ", "하트 고양이", "A black cat with a white chest hugging a big heart, hearts floating.")
q = cat(k, "black", 50, 52, 0.86, eyes="happy", arms=("front", "front"))
q.shape("pop", BO, 2.4, heart(50, 74, 24))
q.fill("#FFFFFF90", ell(43, 69, 2.6, 1.6))
paw(q, 37, 70, 5.4, "#3F3A47")
paw(q, 63, 70, 5.4, "#3F3A47")
bhearts(k, ((86, 16, 10, "popL"), (12, 22, 7, "pop2L")))
k = catpack("catSing", "Cat sings", "うたうねこ", "노래하는 고양이", "A grey tabby in periwinkle headphones singing along, blue notes floating.")
cat(k, "grey", 48, 54, 0.84, eyes="happy", mouth="open", arms=("front", "front"), phones=True)
bnote(k, 88, 18, 0.6, None, True)
bnote(k, 12, 28, 0.45)
k = catpack("catDance", "Dancing cat", "おどるねこ", "춤추는 고양이", "An orange tabby dancing on its back paws, paws up, then out.")
q = cat(k, "orange", 50, 56, 0.8, eyes="happy", mouth="open", arms=("up", "up"), legs="stand", alt_arms=("out", "high"))
dashes(q, k)
bnote(k, 88, 74, 0.45)
k = catpack("catSelfie", "Selfie cat", "じどりねこ", "셀카 고양이", "A calico cat taking a selfie with a little camera held up high, winking.")
q = cat(k, "calico", 44, 54, 0.82, eyes="wink", mouth="open", arms=("rest", "high"))
q.shape("pop", BO, 2, P("M 74 14 L 92 14 Q 94 14 94 16 L 94 28 Q 94 30 92 30 L 74 30 Q 72 30 72 28 L 72 16 Q 72 14 74 14 Z"))
q.shape("#3A3440", BO, 1.4, ell(83, 22, 4.2, 4.2))
q.fill("#FFFFFF", ell(81.8, 20.8, 1.2, 1.2))
paw(q, 82, 30, 5, "#FFFFFF")
bsparkles(k, ((96, 6, 4.4, "#FFFFFF"), (64, 6, 3, "pop2L")))
k = catpack("catPino", "Cat and Pino", "ねことピノ", "고양이와 피노", "The cream cat and Pino the budgie side by side, friends, a heart above.")
cat(k, "cream", 38, 56, 0.72, eyes="happy", arms=("rest", "out"), tail=False)
budgie(k, "lutino", 79, 66, 0.4, eyes="happy", wings=("down", "wave"))
bhearts(k, ((60, 14, 11, "popL"),))

MOTIONS.update({
    ("cats", "catLoaf"): "breathe", ("cats", "catSleep"): "breathe", ("cats", "catStretch"): "squish",
    ("cats", "catYarn"): "wiggle", ("cats", "catButterfly"): "float", ("cats", "catHeart"): "pulse",
    ("cats", "catDance"): "bounce", ("cats", "catKnead"): "squish",
})

# ---------------------------------------------------------------------------------------------------------------
# Dogs pack: chubby original pups in the bears' and cats' style, seven breeds: shiba (matching the Kawaii shiba),
# corgi, apricot toy poodle, pug, golden retriever puppy, dachshund and a white Maltese.

DOG_BREEDS = {
    "shiba":     dict(body="#F2A65A", muzzle="#FFF6EA", belly="#FFF6EA", ear="#F2A65A", inner="#FFF6EA", ears="pointed", tail="curl"),
    "corgi":     dict(body="#F0A050", muzzle="#FFFFFF", belly="#FFFFFF", ear="#F0A050", inner="#FFD9C2", ears="big", tail="stub"),
    "poodle":    dict(body="#F6C08A", muzzle="#FBD9B2", belly="#FBD9B2", ear="#EDB074", inner=None, ears="curly", tail="pom"),
    "pug":       dict(body="#EBD1A6", muzzle="#4A4048", belly="#F6E6C8", ear="#4A4048", inner=None, ears="folded", tail="curl"),
    "golden":    dict(body="#F2C46B", muzzle="#FFE6B0", belly="#FFE6B0", ear="#E2A64A", inner=None, ears="floppy", tail="plume"),
    "dachshund": dict(body="#A3603A", muzzle="#C48455", belly="#C48455", ear="#7E4626", inner=None, ears="long", tail="thin"),
    "maltese":   dict(body="#FFFFFF", muzzle="#FFFFFF", belly="#F7F3FA", ear="#F4EEF6", inner=None, ears="silky", tail="plume"),
}
DOG_PAD = "#4A4048"


def dog(a, breed, x=50, y=50, s=1.0, rot=0.0, flip=False, eyes="open", mouth="smile", arms=("rest", "rest"), legs="sit",
        phones=False, alt_arms=None, wag=True, shape="sit"):
    c = DOG_BREEDS[breed]
    q = Place(a, x, y, s, rot, flip)
    O = BO
    dark = breed == "dachshund"

    def tail(turn):
        kinds = {
            "curl": P("M 72 80 Q 92 80 90 64 Q 88 56 82 60 Q 80 64 85 66"),
            "stub": P("M 74 82 Q 82 80 84 74"),
            "pom": P("M 74 80 Q 84 76 86 66"),
            "plume": P("M 72 82 Q 94 80 94 60"),
            "thin": P("M 74 82 Q 90 80 94 68"),
        }
        d = rot_about(kinds[c["tail"]], 72, 82, turn)
        q.line(O, 12 if c["tail"] != "thin" else 9, d)
        q.line(c["body"] if c["tail"] != "plume" else c["ear"], 7.6 if c["tail"] != "thin" else 4.8, d)
        if c["tail"] == "pom":
            end = rot_about(P("M 86 64"), 72, 82, turn).split()
            q.shape(c["body"], O, 2.2, ell(float(end[1]), float(end[2]), 7, 7))

    if wag:
        with tagged(a, "!alt"):
            tail(0)
        with tagged(a, "alt"):
            tail(-22)
    else:
        tail(0)
    # ears that stand up go behind the head
    if c["ears"] in ("pointed", "big"):
        tall = 4 if c["ears"] == "big" else 0
        for side in (-1, 1):
            sx = lambda v: 50 + side * (v - 50)
            q.shape(c["ear"], O, 2.4, P("M", sx(23), 34, "Q", sx(20), 12 - tall, sx(27), 6 - tall, "Q", sx(32), 5 - tall, sx(44), 19, "Z"))
            q.fill(c["inner"], P("M", sx(27), 28, "Q", sx(26), 15 - tall, sx(29), 11 - tall, "Q", sx(32), 11 - tall, sx(38), 20, "Z"))
    if c["ears"] == "curly":
        for (u, v) in ((40, 15), (50, 11), (60, 15)):
            q.shape(c["body"], O, 2.2, ell(u, v, 8, 7))
    if legs in ("stand", "step"):
        short = 6 if breed == "dachshund" else 0
        for side in (-1, 1):
            end = (50 + side * 13, 98 - short) if not (legs == "step" and side == 1) else (80, 94 - short)
            limb(q, P("M", 50 + side * 12, 84, "L", *end), 10, c["body"])
            q.shape(c["body"], O, 2.2, ell(end[0] + side * 1.4, end[1], 7.4, 4.8))
            q.fill(DOG_PAD + "C0", ell(end[0] + side * 1.4, end[1] + 0.8, 3.4, 2.2))
    if shape == "wide":
        body = P("M 13 66 C 13 40 30 16 50 16 C 70 16 87 40 87 66 C 87 86 74 92 50 92 C 26 92 13 86 13 66 Z")
    else:
        body = P("M 22 46 C 20 24 34 15 50 15 C 66 15 80 24 78 46 C 86 58 84 84 70 90 C 61 94 39 94 30 90 C 16 84 14 58 22 46 Z")
    q.shape(c["body"], O, 2.6, body)
    q.fill(c["belly"], ell(50, 73, 14, 12.5))
    if breed == "corgi":
        q.fill("#FFFFFF", P("M 46 20 Q 50 17 54 20 L 57 42 L 43 42 Z"))
    if breed == "shiba":
        for side in (-1, 1):
            q.fill(c["muzzle"], ell(50 + side * 14, 49, 8, 6))
    q.line(O, 2.6, body)
    if breed == "pug":
        q.line("#C9AE84", 1.6, P("M 42 24 Q 50 21 58 24 M 44 29 Q 50 27 56 29"))
    # ears that hang go over the head's sides
    hang = {"floppy": 56, "long": 64, "silky": 68}
    if c["ears"] in hang:
        lo = hang[c["ears"]]
        for side in (-1, 1):
            sx = lambda v: 50 + side * (v - 50)
            q.shape(c["ear"], O, 2.4, P("M", sx(30), 20, "Q", sx(16), 20, sx(13), 38, "Q", sx(11), lo - 4, sx(18), lo, "Q", sx(26), lo + 1, sx(28), lo - 10,
                                        "Q", sx(30), 34, sx(34), 24, "Z"))
            if c["ears"] == "silky":
                for v in (42, 52):
                    q.line("#E2DAE8", 1.2, P("M", sx(19), v, "Q", sx(21), v + 6, sx(19), v + 10))
    if c["ears"] == "curly":
        for side in (-1, 1):
            sx = lambda v: 50 + side * (v - 50)
            for (u, v) in ((21, 32), (17, 42), (21, 52)):
                q.shape(c["ear"], O, 2, ell(sx(u), v, 7, 6.4))
    if c["ears"] == "folded":
        for side in (-1, 1):
            sx = lambda v: 50 + side * (v - 50)
            q.shape(c["ear"], O, 2, P("M", sx(25), 18, "Q", sx(30), 12, sx(38), 17, "Q", sx(32), 20, sx(24), 30, "Q", sx(19), 26, sx(25), 18, "Z"))
    if breed == "maltese":
        q.shape("pop", O, 2, P("M 50 12 L 40 6 L 40 18 Z M 50 12 L 60 6 L 60 18 Z"))
        q.shape("pop", O, 1.6, ell(50, 12, 2.6, 2.6))

    def draw_arm(side, pose):
        if pose == "none":
            return
        sx = lambda v: 50 + side * (v - 50)
        (cx, cy), (px, py) = ARMS[pose]
        limb(q, P("M", sx(73), 60, "Q", sx(cx), cy, sx(px), py), colour=c["body"])
        paw(q, sx(px), py, colour=c["body"])

    for k, side in enumerate((-1, 1)):
        if alt_arms and alt_arms[k] != arms[k]:
            with tagged(a, "!alt"):
                draw_arm(side, arms[k])
            with tagged(a, "alt"):
                draw_arm(side, alt_arms[k])
        else:
            draw_arm(side, arms[k])
    if legs == "sit":
        for side in (-1, 1):
            fx = 50 + side * 15
            q.shape(c["body"], O, 2.4, ell(fx, 88, 8.8, 7))
            q.fill(DOG_PAD + "C0", ell(fx, 89.6, 4.2, 3.2))
            for ddx in (-3.6, 0, 3.6):
                q.fill(DOG_PAD + "C0", ell(fx + ddx, 84 - (0 if ddx else 0.7), 1.2, 1.1))
    # face
    ink = O
    for k, ex in enumerate((38, 62)):
        if eyes == "closed" or (eyes == "wink" and k == 1):
            q.line(ink, 2.2, P("M", ex - 3.2, 40, "Q", ex, 43.4, ex + 3.2, 40))
        elif eyes == "happy":
            q.line(ink, 2.2, P("M", ex - 3.2, 41.6, "Q", ex, 37, ex + 3.2, 41.6))
        else:
            r = 1.18 if breed == "pug" else 1
            with tagged(a, "!blink"):
                q.fill(O, ell(ex, 40, 2.9 * r, 3.4 * r))
                q.fill("#FFFFFF", ell(ex + 1, 38.6, 1.1, 1.1))
            with tagged(a, "blink"):
                q.line(ink, 2.2, P("M", ex - 3.2, 40, "Q", ex, 43, ex + 3.2, 40))
        if breed == "shiba" and eyes != "closed":
            q.fill(c["muzzle"], ell(ex, 33.6, 2.2, 1.4))
    for bx in (29.5, 70.5):
        q.fill("#FF9DBBA8", ell(bx, 47.5, 4.4, 2.6))
    q.fill(c["muzzle"], ell(50, 49.5, 10.5, 7.8))
    q.fill("#2E2A32", ell(50, 45.6, 3.4, 2.4))
    q.fill("#FFFFFF80", ell(49, 44.9, 1.1, 0.6))
    line_ink = "#F3E6EE" if breed == "pug" else O
    if mouth == "smile":
        q.line(line_ink, 1.8, P("M 50 48 L 50 49.6 M 46 49.4 Q 48 52.4 50 49.8 Q 52 52.4 54 49.4"))
    elif mouth in ("open", "tongue"):
        q.line(line_ink, 1.6, P("M 50 48 L 50 49.4"))
        q.shape("#7A3346", O, 1.4, P("M 45.4 49.6 Q 50 48.6 54.6 49.6 Q 54.2 55.6 50 56 Q 45.8 55.6 45.4 49.6 Z"))
        q.shape("#FF8FB0", O, 1.2, P("M 47.4 53 Q 47 59.6 50 60 Q 53 59.6 52.6 53 Z"))
        q.line("#E56F93", 0.9, P("M 50 54 L 50 58"))
    if phones:
        q.line(O, 8, P("M 25 39 Q 22 6 50 6 Q 78 6 75 39"))
        q.line(PHONES, 4.4, P("M 25 39 Q 22 6 50 6 Q 78 6 75 39"))
        for side in (-1, 1):
            cx = 50 + side * 27
            q.shape(PHONES, O, 2.4, ell(cx, 39, 6.4, 9.4))
            q.shape(PHONES_DARK, "-", 0, ell(cx + side * 1.6, 39, 3, 6))
    return q


def dogpack(key, en, ja, ko, about):
    return art(key, "dogs", en, ja, ko, about)


def speed(a, pts):
    with tagged(a, "fx"):
        for (x1, y1, x2, y2) in pts:
            a.line(BEAR_NOTE, 2.4, P("M", x1, y1, "L", x2, y2))


d = dogpack("dogSit", "Golden pup", "ゴールデンのこいぬ", "골든 강아지", "A golden retriever puppy sitting, floppy ears, tail wagging.")
dog(d, "golden", 48, 52, 0.86, mouth="tongue")
d = dogpack("dogWag", "Happy wag", "しっぽふりふり", "꼬리 살랑", "The shiba (like the Kawaii shiba) sitting with its curly tail wagging hard.")
dog(d, "shiba", 46, 52, 0.86, eyes="happy", mouth="tongue")
speed(d, ((88, 50, 96, 46), (90, 60, 98, 60), (88, 70, 96, 74)))
d = dogpack("dogZoomies", "Zoomies", "ダッシュ", "우다다", "A corgi doing zoomies, mid-run with speed lines behind it.")
dog(d, "corgi", 54, 56, 0.78, rot=-10, eyes="happy", mouth="tongue", arms=("out", "up"), legs="step", alt_arms=("up", "out"))
speed(d, ((4, 40, 18, 40), (2, 52, 16, 52), (6, 64, 20, 64)))
d = dogpack("dogPlayBow", "Play bow", "あそぼ！", "놀자!", "A pug in a play bow: front low with paws out, ready to play.")
q = dog(d, "pug", 50, 50, 0.86, rot=-8, eyes="open", mouth="tongue", arms=("none", "none"), legs="none", shape="wide")
for side in (-1, 1):
    q.shape("#EBD1A6", BO, 2.2, ell(50 + side * 16, 92, 10, 5.4))
d = dogpack("dogBall", "Ball!", "ボールくわえ", "공 물기", "A golden puppy proudly holding a tennis ball in its mouth.")
q = dog(d, "golden", 50, 52, 0.86, eyes="happy", mouth="smile")
q.shape("#D8F06A", BO, 2.2, ell(50, 55, 8.6, 8.6))
q.line("#FFFFFF", 1.6, P("M 42.6 51 Q 50 56 57.4 51 M 42.6 59 Q 50 54 57.4 59"))
d = dogpack("dogFrisbee", "Frisbee catch", "フリスビーキャッチ", "원반 캐치", "An apricot toy poodle leaping to catch a frisbee in the theme colour.")
q = dog(d, "poodle", 46, 58, 0.78, rot=-6, eyes="happy", mouth="open", arms=("up", "up"), legs="step")
d.shape("pop", BO, 2.4, ell(80, 18, 14, 5.4))
d.line("popL", 2, ell(80, 17, 9, 3))
speed(d, ((60, 6, 66, 10), (94, 30, 88, 28)))
d = dogpack("dogBeg", "Treat please", "おやつちょうだい", "간식 주세요", "A dachshund begging with both paws up, a bone floating above.")
dog(d, "dachshund", 50, 58, 0.82, eyes="open", mouth="smile", arms=("kneadUp", "kneadUp"), alt_arms=("kneadDown", "kneadDown"))
with tagged(d, "fx"):
    d.shape("#FFF4E0", BO, 2, P("M 38 8 Q 34 4 38 2 Q 42 2 42 6 L 58 6 Q 58 2 62 2 Q 66 4 62 8 Q 66 12 62 14 Q 58 14 58 10 L 42 10 Q 42 14 38 14 Q 34 12 38 8 Z"))
d = dogpack("dogSleep", "Belly-up nap", "へそてんねんね", "배꼽 낮잠", "A white Maltese asleep on its back on a blanket, paws curled up, Zzz.")
d.shape("pop2L", BO, 2.4, P("M 6 60 Q 6 52 16 52 L 84 52 Q 94 52 94 60 L 94 92 Q 94 98 86 98 L 14 98 Q 6 98 6 90 Z"))
dog(d, "maltese", 48, 58, 0.8, eyes="closed", mouth="tongue", arms=("kneadUp", "kneadUp"), legs="sit", wag=False)
zzz(d, 80, 16, 0.8)
d = dogpack("dogPeek", "Peekaboo pup", "ひょっこりわんこ", "빼꼼 강아지", "A pug peeking over a ledge in the theme colour.")
dog(d, "pug", 50, 60, 1.0, arms=("none", "none"), legs="none", wag=False)
ledge(d, "popL")
d = dogpack("dogHighFive", "High five", "ハイタッチ", "하이파이브", "A golden puppy holding up a paw for a high five, paw pad showing.")
q = dog(d, "golden", 46, 54, 0.84, eyes="happy", mouth="tongue", arms=("rest", "wave"), alt_arms=("rest", "waveBent"))
for tag, (px, py) in (("!alt", (86, 30)), ("alt", (92, 32))):
    with tagged(d, tag):
        q.shape("#F2C46B", BO, 2.2, ell(px, py, 7.4, 7.4))
        q.fill(DOG_PAD + "C0", ell(px, py + 1.6, 3.4, 2.6))
        for dx in (-3.4, 0, 3.4):
            q.fill(DOG_PAD + "C0", ell(px + dx, py - 3 - (0.6 if dx == 0 else 0), 1.2, 1.1))
bsparkles(d, ((92, 8, 4.4, "popL"),))
d = dogpack("dogSing", "Pup sings", "うたうわんこ", "노래하는 강아지", "A corgi in periwinkle headphones singing, blue notes floating.")
dog(d, "corgi", 48, 54, 0.84, eyes="happy", mouth="open", arms=("front", "front"), phones=True)
bnote(d, 88, 18, 0.6, None, True)
bnote(d, 12, 28, 0.45)
d = dogpack("dogDance", "Dancing pup", "おどるわんこ", "춤추는 강아지", "An apricot poodle dancing on its back paws, paws up then out.")
q = dog(d, "poodle", 50, 56, 0.8, eyes="happy", mouth="open", arms=("up", "up"), legs="stand", alt_arms=("out", "high"))
dashes(q, d)
bnote(d, 88, 76, 0.45)
d = dogpack("dogWalkies", "Walkies!", "おさんぽ", "산책 가자", "A shiba holding its leash in its mouth, ready for a walk.")
q = dog(d, "shiba", 46, 54, 0.84, eyes="happy", mouth="smile", legs="stand")
q.line(BO, 5, P("M 44 54 Q 46 58 56 56 Q 72 54 76 70 Q 80 84 70 90"))
q.line("pop", 2.6, P("M 44 54 Q 46 58 56 56 Q 72 54 76 70 Q 80 84 70 90"))
q.shape("-", BO, 5, ell(66, 92, 6, 4))
q.shape("-", "pop", 2.6, ell(66, 92, 6, 4))
q.fill("#C9C9D6", ell(44, 54, 2.4, 2.4))
d = dogpack("dogBirthday", "Birthday pup", "おたんじょうびわんこ", "생일 강아지", "A dachshund in a striped party hat, confetti flying.")
q = dog(d, "dachshund", 50, 56, 0.82, eyes="happy", mouth="tongue")
q.shape("pop", BO, 2.2, P("M 50 -4 L 38 18 Q 50 22 62 18 Z"))
q.line("#FFFFFF", 2.2, P("M 44 8 L 56 10 M 41 14 L 59 16"))
q.shape("#FFE29A", BO, 1.6, ell(50, -4, 3.4, 3.4))
with tagged(d, "fx"):
    for (u, v, t) in ((12, 20, "pop"), (88, 16, "pop2"), (16, 56, "#FFE29A"), (86, 52, "popL"), (24, 8, "pop2L")):
        d.shape(t, BO, 1, P("M", u - 2, v - 1.2, "L", u + 2, v - 2, "L", u + 2.4, v + 1.2, "L", u - 1.6, v + 2, "Z"))
d = dogpack("dogPino", "Pup and Pino", "わんことピノ", "강아지와 피노", "A white Maltese with Pino the budgie perched on its head, both happy.")
dog(d, "maltese", 50, 62, 0.74, eyes="happy", mouth="tongue")
budgie(d, "lutino", 50, 19, 0.3, eyes="happy", beak="open")
bnote(d, 86, 18, 0.45)
d = dogpack("dogMaltese", "Maltese", "マルチーズ", "말티즈", "A fluffy white Maltese sitting with a pink bow and silky ears.")
dog(d, "maltese", 48, 52, 0.86)
d = dogpack("dogPug", "Pug", "パグ", "퍼그", "A pug sitting with its tongue out and a wrinkly forehead.")
dog(d, "pug", 48, 52, 0.86, mouth="tongue")

MOTIONS.update({
    ("dogs", "dogWag"): "wiggle", ("dogs", "dogZoomies"): "bounce", ("dogs", "dogPlayBow"): "wiggle",
    ("dogs", "dogFrisbee"): "float", ("dogs", "dogBeg"): "bob", ("dogs", "dogSleep"): "breathe",
    ("dogs", "dogDance"): "bounce", ("dogs", "dogBirthday"): "hose", ("dogs", "dogHighFive"): "bob",
})

# ---------------------------------------------------------------------------------------------------------------
# Bunnies pack: chubby original bunnies in the same style, upright or lop ears, in white, cream, grey, brown and
# Dutch (black and white). Pink nose with an ω or x mouth, cotton tail, long hind feet with toe beans.

BUN_COATS = {
    "white": dict(body="#FFFFFF", belly="#F5F1F8", inner="#FFC9D9", ink=BO, patches=None),
    "cream": dict(body="#FBE7CB", belly="#FFF6EA", inner="#FFC2D2", ink=BO, patches=None),
    "grey":  dict(body="#BEC2CD", belly="#EEF0F5", inner="#FFC9D9", ink=BO, patches=None),
    "brown": dict(body="#B98457", belly="#EBCFAC", inner="#F4B6C4", ink=BO, patches=None),
    "dutch": dict(body="#FFFFFF", belly="#FFFFFF", inner="#F4B6C4", ink=BO, ear="#4A4450",
                  patches=["M 0 0 L 46 0 L 46 20 Q 42 40 24 50 L 0 52 Z", "M 100 0 L 54 0 L 54 20 Q 58 40 76 50 L 100 52 Z",
                           ]),
}
BUN_PAD = "#FFB3C7"
DUTCH = "#4A4450"


def bunny(a, coat, x=50, y=50, s=1.0, rot=0.0, flip=False, eyes="open", mouth="w", arms=("rest", "rest"), legs="sit",
          ears="up", phones=False, alt_arms=None, wiggle=True, shape="sit"):
    c = BUN_COATS[coat]
    q = Place(a, x, y, s, rot, flip)
    O = BO
    dy = 12 if shape == "loaf" else 0
    ear_col = c.get("ear", c["body"])
    # cotton tail peeking out
    q.shape("#FFFFFF" if coat != "brown" else "#F3E2CC", O, 2.2, ell(78, 84, 7, 6.4))

    def upright(side, turn):
        sx = lambda v: 50 + side * (v - 50)
        ear = P("M", sx(36), 24 + dy, "Q", sx(26), 4 + dy, sx(34), -4 + dy, "Q", sx(42), -6 + dy, sx(46), 8 + dy, "Q", sx(48), 16 + dy, sx(46), 24 + dy, "Z")
        inner = P("M", sx(38), 20 + dy, "Q", sx(32), 6 + dy, sx(36), 1 + dy, "Q", sx(41), 0 + dy, sx(43), 9 + dy, "Q", sx(44), 14 + dy, sx(42), 20 + dy, "Z")
        q.shape(ear_col, O, 2.4, rot_about(ear, sx(41), 24 + dy, side * turn))
        q.fill(c["inner"], rot_about(inner, sx(41), 24 + dy, side * turn))

    if ears == "up":
        for side in (-1, 1):
            if wiggle and side == 1:
                with tagged(a, "!alt"):
                    upright(side, 0)
                with tagged(a, "alt"):
                    upright(side, 16)
            else:
                upright(side, 0)
    if legs in ("stand", "step"):
        for side in (-1, 1):
            end = (50 + side * 13, 97) if not (legs == "step" and side == 1) else (80, 93)
            limb(q, P("M", 50 + side * 12, 84, "L", *end), 10, c["body"])
            q.shape(c["body"], O, 2.2, ell(end[0] + side * 2, end[1], 9, 4.8))
            q.fill(BUN_PAD, ell(end[0] + side * 2, end[1] + 0.8, 4, 2.2))
    if shape == "loaf":
        body = P("M 13 70 C 13 44 30 26 50 26 C 70 26 87 44 87 70 C 87 86 74 92 50 92 C 26 92 13 86 13 70 Z")
    elif shape == "flop":
        body = P("M 6 76 C 6 58 26 46 50 46 C 74 46 94 58 94 76 C 94 90 78 94 50 94 C 22 94 6 90 6 76 Z")
    else:
        body = P("M 22 46 C 20 24 34 15 50 15 C 66 15 80 24 78 46 C 86 58 84 84 70 90 C 61 94 39 94 30 90 C 16 84 14 58 22 46 Z")
    q.shape(c["body"], O, 2.6, body)
    if c["patches"]:
        for d in c["patches"]:
            q.shape(DUTCH, "-", 0, d if shape == "sit" else rot_about(d, 50, 50, 0), atop=True)
    if shape == "sit":
        q.fill(c["belly"], ell(50, 73, 14, 12.5))
    q.line(O, 2.6, body)
    if ears == "lop":
        for side in (-1, 1):
            sx = lambda v: 50 + side * (v - 50)
            top = 20 + dy if shape != "flop" else 54
            lo = top + 40 if shape != "flop" else top + 22
            q.shape(ear_col, O, 2.4, P("M", sx(32), top, "Q", sx(16), top, sx(12), top + 18, "Q", sx(10), lo - 4, sx(17), lo, "Q", sx(25), lo + 1,
                                       sx(26), lo - 12, "Q", sx(28), top + 14, sx(36), top + 4, "Z"))
            q.fill(c["inner"], P("M", sx(26), top + 8, "Q", sx(17), top + 12, sx(16), lo - 8, "Q", sx(19), lo - 3, sx(21), lo - 10, "Q", sx(22), top + 16, sx(27), top + 10, "Z"))

    def draw_arm(side, pose):
        if pose == "none":
            return
        sx = lambda v: 50 + side * (v - 50)
        (cx, cy), (px, py) = ARMS[pose]
        limb(q, P("M", sx(73), 60, "Q", sx(cx), cy, sx(px), py), colour=c["body"])
        paw(q, sx(px), py, colour=c["body"])

    for k, side in enumerate((-1, 1)):
        if alt_arms and alt_arms[k] != arms[k]:
            with tagged(a, "!alt"):
                draw_arm(side, arms[k])
            with tagged(a, "alt"):
                draw_arm(side, alt_arms[k])
        else:
            draw_arm(side, arms[k])
    if legs == "sit" and shape == "sit":
        for side in (-1, 1):
            fx = 50 + side * 16
            q.shape(c["body"], O, 2.4, ell(fx, 88, 10, 6.6))
            q.fill(BUN_PAD, ell(fx + side * 2, 89.4, 4.6, 3))
            for ddx in (-4.4, -1.2, 2):
                q.fill(BUN_PAD, ell(fx + side * (ddx - 1), 84.6, 1.2, 1.1))
    if shape == "loaf":
        for side in (-1, 1):
            q.shape(c["body"], O, 2.2, ell(50 + side * 11, 89, 7, 4.6))
    # face
    fy = 41 + dy if shape != "flop" else 66
    light = coat == "dutch"
    for k, ex in enumerate((38, 62)):
        if eyes == "closed" or (eyes == "wink" and k == 1):
            q.line("#F6EAF2" if light else O, 2.2, P("M", ex - 3.2, fy, "Q", ex, fy + 3.4, ex + 3.2, fy))
        elif eyes == "happy":
            q.line("#F6EAF2" if light else O, 2.2, P("M", ex - 3.2, fy + 1.6, "Q", ex, fy - 3, ex + 3.2, fy + 1.6))
        else:
            with tagged(a, "!blink"):
                if light:
                    q.fill("#FFFFFF", ell(ex, fy, 4, 4.5))
                q.fill(O, ell(ex, fy, 2.9, 3.4))
                q.fill("#FFFFFF", ell(ex + 1, fy - 1.4, 1.1, 1.1))
            with tagged(a, "blink"):
                q.line("#F6EAF2" if light else O, 2.2, P("M", ex - 3.2, fy, "Q", ex, fy + 3, ex + 3.2, fy))
    for bx in (29.5, 70.5):
        q.fill("#FF9DBBA8", ell(bx, fy + 7, 4.4, 2.6))
    # nose twitches with the blink beat
    with tagged(a, "!flap"):
        q.fill("#F58FAE", ell(50, fy + 4.6, 2.2, 1.6))
    with tagged(a, "flap"):
        q.fill("#F58FAE", ell(50, fy + 4.2, 2.6, 1.4))
    my = fy + 6.4
    if mouth == "w":
        q.line(O, 1.7, P("M", 46.6, my, "Q", 48.3, my + 2.6, 50, my + 0.4, "Q", 51.7, my + 2.6, 53.4, my))
    elif mouth == "x":
        q.line(O, 1.7, P("M", 50, my - 0.6, "L", 50, my + 1.2, "M", 47.6, my + 3.2, "L", 50, my + 1.2, "L", 52.4, my + 3.2))
    elif mouth == "open":
        q.shape("#7A3346", O, 1.4, P("M", 46.4, my, "Q", 50, my - 0.6, 53.6, my, "Q", 53.2, my + 5.4, 50, my + 5.8, "Q", 46.8, my + 5.4, 46.4, my, "Z"))
        q.fill("#FF8FB0", ell(50, my + 3.8, 1.8, 1.2))
    if phones:
        q.line(O, 8, P("M", 25, fy - 2, "Q", 22, 8, 50, 8, "Q", 78, 8, 75, fy - 2))
        q.line(PHONES, 4.4, P("M", 25, fy - 2, "Q", 22, 8, 50, 8, "Q", 78, 8, 75, fy - 2))
        for side in (-1, 1):
            cx = 50 + side * 27
            q.shape(PHONES, O, 2.4, ell(cx, fy - 1, 6.4, 9.4))
            q.shape(PHONES_DARK, "-", 0, ell(cx + side * 1.6, fy - 1, 3, 6))
    return q


def bunpack(key, en, ja, ko, about):
    return art(key, "bunnies", en, ja, ko, about)


def flower(q, x, y, r=5, tone_="popL"):
    for k in range(5):
        t = k * 2 * math.pi / 5 - math.pi / 2
        q.shape(tone_, BO, 1.4, ell(x + r * math.cos(t), y + r * math.sin(t), r * 0.62, r * 0.62))
    q.shape("#FFE29A", BO, 1.2, ell(x, y, r * 0.5, r * 0.5))


def carrot(q, x, y, rot=-30):
    d = rot_about(P("M", x - 4.4, y - 10, "Q", x, y - 12, x + 4.4, y - 10, "Q", x + 2, y + 6, x, y + 12, "Q", x - 2, y + 6, x - 4.4, y - 10, "Z"), x, y, rot)
    q.shape("#FF9D4D", BO, 2, d)
    for k in (-4, 0):
        q.line("#E57F30", 1.2, rot_about(P("M", x - 2.6, y + k, "L", x + 0.6, y + k + 1), x, y, rot))
    leaf = rot_about(P("M", x - 3, y - 11, "Q", x - 6, y - 20, x - 1, y - 18, "Q", x, y - 22, x + 2, y - 18, "Q", x + 6, y - 20, x + 3, y - 11, "Z"), x, y, rot)
    q.shape("#8FD18B", BO, 1.6, leaf)


u = bunpack("bunHop", "Hop hop", "ぴょんぴょん", "깡충깡충", "A white bunny mid-hop, ears up, one foot kicked back.")
q = bunny(u, "white", 50, 58, 0.78, rot=-8, eyes="happy", mouth="open", arms=("rest", "out"), legs="step")
speed(u, ((4, 70, 16, 70), (6, 80, 18, 80)))
u = bunpack("bunBinky", "Binky!", "うれしいジャンプ", "신나는 점프", "A cream bunny doing a happy twisting binky jump, sparkles around it.")
bunny(u, "cream", 50, 52, 0.78, rot=14, eyes="happy", mouth="open", arms=("out", "up"), legs="step", alt_arms=("up", "out"))
bsparkles(u, ((10, 20, 5, "popL"), (90, 70, 4.4, "pop2L"), (84, 10, 3.4, "popL")))
u = bunpack("bunLoaf", "Bunny loaf", "うさぎパン", "식빵 토끼", "A grey bunny tucked into a round loaf, ears up, eyes closed.")
bunny(u, "grey", 50, 54, 0.86, eyes="closed", shape="loaf", arms=("none", "none"), legs="none")
u = bunpack("bunCarrot", "Carrot munch", "にんじんもぐもぐ", "당근 냠냠", "A brown bunny munching a carrot held in both paws.")
q = bunny(u, "brown", 50, 54, 0.84, eyes="happy", mouth="w", arms=("front", "front"))
carrot(q, 50, 66, -20)
paw(q, 42, 70, 5, "#B98457")
paw(q, 58, 64, 5, "#B98457")
u = bunpack("bunStrawberry", "Strawberry", "いちごうさぎ", "딸기 토끼", "A white bunny hugging a big strawberry.")
q = bunny(u, "white", 50, 54, 0.84, eyes="open", mouth="w", arms=("front", "front"))
q.shape("#FF7D98", BO, 2.2, P("M 50 88 Q 34 80 34 68 Q 34 58 44 59 Q 50 60 56 59 Q 66 58 66 68 Q 66 80 50 88 Z"))
for (u_, v_) in ((42, 66), (50, 72), (58, 66), (46, 78), (54, 78)):
    q.fill("#FFE6A0", ell(u_, v_, 0.9, 1.3))
q.shape("#8FD18B", BO, 1.6, P("M 50 60 Q 42 60 38 56 Q 44 54 48 56 Q 50 52 52 56 Q 56 54 62 56 Q 58 60 50 60 Z"))
paw(q, 36, 70, 5)
paw(q, 64, 70, 5)
u = bunpack("bunFlop", "Flopped", "ぺたんこねんね", "철퍼덕 낮잠", "A white lop bunny flopped flat on its tummy fast asleep, ears down, Zzz.")
bunny(u, "white", 50, 50, 0.92, eyes="closed", mouth="x", ears="lop", shape="flop", arms=("none", "none"), legs="none")
zzz(u, 80, 24, 0.8)
u = bunpack("bunBurrow", "Burrow peek", "あなからひょっこり", "굴에서 빼꼼", "A grey bunny peeking out of its burrow, paws on the edge.")
bunny(u, "grey", 50, 54, 0.9, arms=("none", "none"), legs="none")
u.shape("#C9A27A", BO, 2.4, P("M 0 100 L 0 76 Q 10 62 30 64 Q 50 58 70 64 Q 90 62 100 76 L 100 100 Z"))
u.fill("#5B4636", ell(50, 72, 26, 5))
u.shape("#C9A27A", BO, 2.4, P("M 2 100 L 4 80 Q 30 74 50 78 Q 70 74 96 80 L 98 100 Z"))
for (u_, v_) in ((14, 88), (86, 90), (30, 94)):
    u.fill("#B48C64", ell(u_, v_, 2.4, 1.4))
paw(Place(u, 50, 50, 1), 40, 77, 5, "#BEC2CD")
paw(Place(u, 50, 50, 1), 60, 77, 5, "#BEC2CD")
u = bunpack("bunWash", "Face wash", "かおあらい", "세수하는 토끼", "A cream bunny washing its face with both paws, eyes closed.")
bunny(u, "cream", 50, 54, 0.84, eyes="closed", mouth="w", arms=("face", "face"), alt_arms=("front", "face"))
u = bunpack("bunTeacup", "Teacup bunny", "ティーカップうさぎ", "찻잔 토끼", "A tiny white bunny sitting in a teacup in the theme colour, steam rising.")
q = bunny(u, "white", 50, 46, 0.7, eyes="happy", mouth="w", arms=("none", "none"), legs="none")
u.shape("#FFFFFF", BO, 2.4, ell(50, 92, 36, 6))
u.line(BO, 7, P("M 78 66 Q 94 66 92 76 Q 90 86 76 84"))
u.line("#FFFFFF", 3, P("M 78 66 Q 94 66 92 76 Q 90 86 76 84"))
u.shape("#FFFFFF", BO, 2.4, P("M 16 62 L 84 62 Q 84 88 62 92 L 38 92 Q 16 88 16 62 Z"))
u.fill("popL", P("M 17.6 74 Q 50 80 82.4 74 Q 78 88 62 92 L 38 92 Q 22 88 17.6 74 Z"))
u.line(BO, 2.4, P("M 16 62 L 84 62 Q 84 88 62 92 L 38 92 Q 16 88 16 62 Z"))
paw(Place(u, 50, 50, 1), 40, 62, 4.6, "#FFFFFF")
paw(Place(u, 50, 50, 1), 60, 62, 4.6, "#FFFFFF")
with tagged(u, "fx"):
    u.line("pop2L", 2.4, P("M 12 40 Q 6 32 12 26 Q 18 20 12 14"))
    u.line("pop2L", 2.4, P("M 88 40 Q 82 32 88 26"))
u = bunpack("bunSing", "Bunny sings", "うたううさぎ", "노래하는 토끼", "A grey bunny in periwinkle headphones singing, blue notes floating.")
bunny(u, "grey", 48, 56, 0.8, eyes="happy", mouth="open", arms=("front", "front"), phones=True)
bnote(u, 90, 30, 0.6, None, True)
bnote(u, 10, 40, 0.45)
u = bunpack("bunDance", "Dancing bunny", "おどるうさぎ", "춤추는 토끼", "A cream bunny dancing on its feet, paws up then out.")
q = bunny(u, "cream", 50, 58, 0.78, eyes="happy", mouth="open", arms=("up", "up"), legs="stand", alt_arms=("out", "high"))
dashes(q, u)
bnote(u, 90, 80, 0.45)
u = bunpack("bunFlower", "Flower gift", "おはなどうぞ", "꽃 선물", "A white bunny holding out a pink flower.")
q = bunny(u, "white", 50, 54, 0.84, eyes="happy", mouth="w", arms=("rest", "front"))
q.line("#6FBF6A", 2.4, P("M 60 72 Q 64 60 66 50"))
q.shape("#8FD18B", BO, 1.2, P("M 63 62 Q 70 58 72 62 Q 68 66 63 62 Z"))
flower(q, 66, 46, 5.4, "popL")
paw(q, 60, 72, 5, "#FFFFFF")
u = bunpack("bunSakura", "Sakura bunny", "さくらうさぎ", "벚꽃 토끼", "A brown lop-eared bunny under a sakura branch, petals drifting.")
u.line("#8C5F45", 3.4, P("M 0 10 Q 30 6 54 14 Q 70 18 90 8"))
u.line("#8C5F45", 2.2, P("M 38 10 Q 42 18 40 24"))
qq = Place(u, 50, 50, 1)
for (u_, v_) in ((14, 10), (30, 8), (40, 24), (60, 16), (80, 12), (94, 6)):
    flower(qq, u_, v_, 4.4, "#FFC9DA")
bunny(u, "brown", 50, 62, 0.74, eyes="closed", mouth="w", ears="lop", arms=("front", "front"))
for tag, pts in (("!alt", ((16, 44), (84, 54), (70, 36))), ("alt", ((18, 50), (82, 60), (72, 42)))):
    with tagged(u, tag):
        for (u_, v_) in pts:
            u.shape("#FFC9DA", BO, 1, P("M", u_, v_ - 2.4, "Q", u_ + 2.6, v_, u_, v_ + 2.4, "Q", u_ - 2.6, v_, u_, v_ - 2.4, "Z"))
u = bunpack("bunMoon", "Moon mochi", "おつきみうさぎ", "달토끼", "A white moon bunny pounding mochi under a big full moon, mallet up and down.")
u.shape("#FFF4C2", BO, 2.4, ell(50, 36, 34, 34))
for (u_, v_, r_) in ((40, 26, 5), (62, 42, 4), (54, 22, 2.6)):
    u.fill("#F6E7A4", ell(u_, v_, r_, r_))
q = bunny(u, "white", 36, 58, 0.66, eyes="happy", mouth="open", arms=("rest", "high"), alt_arms=("rest", "out"))
u.shape("#B07A52", BO, 2.4, P("M 62 82 L 94 82 L 90 98 L 66 98 Z"))
u.shape("#FFFFFF", BO, 2, P("M 66 82 Q 78 72 90 82 Z"))
for tag, (hx, hy, rr) in (("!alt", (78, 26, 0)), ("alt", (84, 60, 60))):
    with tagged(u, tag):
        handle = rot_about(P("M", hx - 1.4, hy, "L", hx + 1.4, hy, "L", hx + 1.4, hy + 18, "L", hx - 1.4, hy + 18, "Z"), hx, hy + 9, rr)
        head = rot_about(P("M", hx - 9, hy - 6, "L", hx + 9, hy - 6, "L", hx + 9, hy + 2, "L", hx - 9, hy + 2, "Z"), hx, hy + 9, rr)
        u.shape("#C99A6A", BO, 1.6, handle)
        u.shape("#B07A52", BO, 2, head)
u = bunpack("bunPino", "Bunny and Pino", "うさぎとピノ", "토끼와 피노", "A grey lop-eared bunny with Pino the budgie perched on its head.")
bunny(u, "grey", 50, 62, 0.74, eyes="happy", mouth="w", ears="lop")
budgie(u, "lutino", 50, 22, 0.3, eyes="happy", beak="open")
bnote(u, 86, 20, 0.45)
u = bunpack("bunLop", "Lop bunny", "たれみみうさぎ", "롭이어 토끼", "A cream lop-eared bunny sitting sweetly, ears hanging.")
bunny(u, "cream", 48, 52, 0.86, ears="lop", mouth="x")
u = bunpack("bunDutch", "Dutch bunny", "ダッチうさぎ", "더치 토끼", "A Dutch bunny (black and white) sitting with its ears up.")
bunny(u, "dutch", 48, 54, 0.86, mouth="x")

MOTIONS.update({
    ("bunnies", "bunHop"): "bounce", ("bunnies", "bunBinky"): "bounce", ("bunnies", "bunLoaf"): "breathe",
    ("bunnies", "bunFlop"): "breathe", ("bunnies", "bunDance"): "bounce", ("bunnies", "bunSakura"): "float",
    ("bunnies", "bunTeacup"): "wobble", ("bunnies", "bunMoon"): "hose", ("bunnies", "bunStrawberry"): "squish",
})

# ---------------------------------------------------------------------------------------------------------------
# Pandas pack: chubby original pandas (white, black ears, eye patches, arms and legs) and a red panda variant.

PANDA_KINDS = {
    "panda": dict(body="#FFFFFF", ear="#3F3A47", inner=None, limb="#3F3A47", pad="#6E6878", belly="#F4F2F7"),
    "red":   dict(body="#DE6E3E", ear="#DE6E3E", inner="#FFF6EE", limb="#5A3A33", pad="#8C6458", belly="#B85A35"),
}
BAMBOO = "#8FD18B"
BAMBOO_DARK = "#5FAE5C"


def panda(a, kind="panda", x=50, y=50, s=1.0, rot=0.0, flip=False, eyes="open", mouth="w", arms=("rest", "rest"), legs="sit",
          phones=False, alt_arms=None, shape="sit", tail=False):
    c = PANDA_KINDS[kind]
    q = Place(a, x, y, s, rot, flip)
    O = BO
    dy = 12 if shape == "loaf" else 0
    if tail:
        t = P("M 72 84 Q 94 86 94 64")
        q.line(O, 14, t)
        q.line(c["body"], 9.6, t)
        for (u, v) in ((88, 80), (93, 71)):
            q.line(c["limb"], 3.2, P("M", u - 4, v - 2, "L", u + 3, v + 2))
    for side in (-1, 1):
        ex = 50 + side * 21
        q.shape(c["ear"], O, 2.4, ell(ex, 19 + dy, 8.6, 8.2))
        if c["inner"]:
            q.fill(c["inner"], ell(ex, 19.6 + dy, 4.8, 4.6))
    if legs in ("stand", "step"):
        for side in (-1, 1):
            end = (50 + side * 13, 98) if not (legs == "step" and side == 1) else (80, 94)
            limb(q, P("M", 50 + side * 12, 84, "L", *end), 10, c["limb"])
            q.shape(c["limb"], O, 2.2, ell(end[0] + side * 1.4, end[1], 7.4, 4.8))
            q.fill(c["pad"], ell(end[0] + side * 1.4, end[1] + 0.8, 4, 2.6))
    if shape == "loaf":
        body = P("M 13 70 C 13 44 30 26 50 26 C 70 26 87 44 87 70 C 87 86 74 92 50 92 C 26 92 13 86 13 70 Z")
    else:
        body = P("M 23 46 C 20 24 34 13 50 13 C 66 13 80 24 77 46 C 86 58 86 84 70 90 C 61 94 39 94 30 90 C 14 84 14 58 23 46 Z")
    q.shape(c["body"], O, 2.6, body)
    if kind == "red" and shape == "sit":
        q.fill(c["belly"], ell(50, 74, 15, 14))
    elif shape == "sit":
        q.fill(c["belly"], ell(50, 73, 14, 12.5))
    q.line(O, 2.6, body)

    def draw_arm(side, pose):
        if pose == "none":
            return
        sx = lambda v: 50 + side * (v - 50)
        (cx, cy), (px, py) = ARMS[pose]
        limb(q, P("M", sx(73), 60, "Q", sx(cx), cy, sx(px), py), colour=c["limb"])
        paw(q, sx(px), py, colour=c["limb"])

    for k, side in enumerate((-1, 1)):
        if alt_arms and alt_arms[k] != arms[k]:
            with tagged(a, "!alt"):
                draw_arm(side, arms[k])
            with tagged(a, "alt"):
                draw_arm(side, alt_arms[k])
        else:
            draw_arm(side, arms[k])
    if legs == "sit" and shape == "sit":
        for side in (-1, 1):
            fx = 50 + side * 15
            q.shape(c["limb"], O, 2.4, ell(fx, 88, 9.4, 7.4))
            q.fill(c["pad"], ell(fx, 89.6, 5, 4))
            for ddx in (-4, 0, 4):
                q.fill(c["pad"], ell(fx + ddx, 83.4 - (0 if ddx else 0.8), 1.5, 1.4))
    if shape == "loaf":
        for side in (-1, 1):
            q.shape(c["limb"], O, 2.2, ell(50 + side * 11, 89, 7, 4.6))
    fy = 40 + dy
    # face markings
    if kind == "panda":
        for side in (-1, 1):
            q.fill(c["ear"], rot_about(ell(50 + side * 11.5, fy + 0.8, 6, 7.6), 50 + side * 11.5, fy + 0.8, side * -28))
    else:
        for side in (-1, 1):
            q.fill("#FFF6EE", ell(50 + side * 15, fy + 9, 9, 6.4))
            q.fill("#FFF6EE", ell(50 + side * 10, fy - 7, 3.2, 2))
        q.fill("#FFF6EE", ell(50, fy + 9, 7, 5.4))
    for k, ex in enumerate((38.5, 61.5)):
        on_dark = kind == "panda"
        lid = "#F6EAF2" if on_dark else O
        if eyes == "closed" or (eyes == "wink" and k == 1):
            q.line(lid, 2.2, P("M", ex - 3, fy + 1, "Q", ex, fy + 4, ex + 3, fy + 1))
        elif eyes == "happy":
            q.line(lid, 2.2, P("M", ex - 3, fy + 2.4, "Q", ex, fy - 2, ex + 3, fy + 2.4))
        else:
            with tagged(a, "!blink"):
                if on_dark:
                    q.fill("#FFFFFF", ell(ex, fy + 1, 3, 3.4))
                    q.fill("#2E2A32", ell(ex + 0.4, fy + 1.4, 2, 2.4))
                else:
                    q.fill(O, ell(ex, fy + 1, 2.9, 3.4))
                q.fill("#FFFFFF", ell(ex + 1.2, fy - 0.2, 0.9, 0.9))
            with tagged(a, "blink"):
                q.line(lid, 2.2, P("M", ex - 3, fy + 1, "Q", ex, fy + 4, ex + 3, fy + 1))
    for bx in (29.5, 70.5):
        q.fill("#FF9DBBA8", ell(bx, fy + 8.6, 4.2, 2.6))
    q.fill(BO, ell(50, fy + 5.6, 2.6, 1.9))
    my = fy + 8.6
    if mouth == "w":
        q.line(O, 1.8, P("M", 46.4, my, "Q", 48.2, my + 2.8, 50, my + 0.6, "Q", 51.8, my + 2.8, 53.6, my))
    elif mouth == "open":
        q.shape("#7A3346", O, 1.6, P("M", 45.8, my, "Q", 50, my - 0.8, 54.2, my, "Q", 53.8, my + 6.4, 50, my + 6.8, "Q", 46.2, my + 6.4, 45.8, my, "Z"))
        q.fill("#FF8FB0", ell(50, my + 4.6, 2.2, 1.4))
    elif mouth == "chew":
        with tagged(a, "!alt"):
            q.line(O, 1.8, P("M", 46.4, my, "Q", 48.2, my + 2.8, 50, my + 0.6, "Q", 51.8, my + 2.8, 53.6, my))
        with tagged(a, "alt"):
            q.shape("#7A3346", O, 1.4, ell(50, my + 1.6, 2.6, 2))
    if phones:
        q.line(O, 8, P("M 25 39 Q 22 4 50 4 Q 78 4 75 39"))
        q.line(PHONES, 4.4, P("M 25 39 Q 22 4 50 4 Q 78 4 75 39"))
        for side in (-1, 1):
            cx = 50 + side * 27
            q.shape(PHONES, O, 2.4, ell(cx, 39, 6.4, 9.4))
            q.shape(PHONES_DARK, "-", 0, ell(cx + side * 1.6, 39, 3, 6))
    return q


def pandapack(key, en, ja, ko, about):
    return art(key, "pandas", en, ja, ko, about)


def bamboo_stalk(a, x, y1, y2, w=6):
    a.shape(BAMBOO, BO, 2.2, P("M", x - w / 2, y1, "L", x + w / 2, y1, "L", x + w / 2, y2, "L", x - w / 2, y2, "Z"))
    yy = y1 + 12
    while yy < y2 - 4:
        a.line(BAMBOO_DARK, 1.8, P("M", x - w / 2, yy, "L", x + w / 2, yy))
        yy += 14


def leaf(a, x, y, rot):
    a.shape(BAMBOO, BO, 1.6, rot_about(P("M", x, y, "Q", x + 6, y - 4, x + 14, y, "Q", x + 6, y + 4, x, y, "Z"), x, y, rot))


n = pandapack("pandaBamboo", "Bamboo munch", "ささもぐもぐ", "대나무 냠냠", "A panda chewing on a bamboo shoot held in both paws.")
q = panda(n, eyes="happy", x=50, y=54, s=0.84, mouth="chew", arms=("front", "front"))
qq = Place(n, 50, 54, 0.84)
qq.shape(BAMBOO, BO, 2, rot_about(P("M 47 46 L 53 46 L 53 82 L 47 82 Z"), 50, 64, 30))
leaf(qq, 58, 50, -40)
leaf(qq, 60, 54, 10)
paw(qq, 42, 72, 5.4, "#3F3A47")
paw(qq, 58, 66, 5.4, "#3F3A47")
n = pandapack("pandaRoll", "Roly-poly", "ころころ", "데굴데굴", "A panda curled up into a ball, rolling over and over.")
panda(n, x=50, y=50, s=0.9, eyes="closed", mouth="w", shape="loaf", arms=("none", "none"), legs="none")
n = pandapack("pandaHug", "Bamboo hug", "ささにぎゅっ", "대나무 꼭", "A panda hugging a tall bamboo stalk, eyes closed, swaying.")
bamboo_stalk(n, 50, 0, 100, 9)
leaf(n, 54, 10, -20)
leaf(n, 46, 22, 200)
panda(n, x=50, y=56, s=0.8, eyes="closed", mouth="w", arms=("front", "front"))
n.shape(BAMBOO, BO, 2.2, P("M 45.5 62 L 54.5 62 L 54.5 82 L 45.5 82 Z"))
for px in (40, 60):
    paw(Place(n, 50, 50, 1), px, 68, 4.6, "#3F3A47")
n = pandapack("pandaSit", "Panda", "パンダ", "판다", "A panda sitting, round and fluffy, a little ω smile.")
panda(n, x=48, y=52, s=0.86)
n = pandapack("pandaBranch", "Branch nap", "えだでおひるね", "나무 낮잠", "A panda asleep draped over a branch, legs dangling, Zzz.")
n.line("#8C5F45", 10, P("M -2 70 Q 50 64 102 72"))
n.line("#A87454", 6, P("M -2 70 Q 50 64 102 72"))
for (u, v) in ((22, 74), (78, 76)):
    limb(Place(n, 50, 50, 1), P("M", u, v, "L", u + (2 if u < 50 else -2), v + 16), 8, "#3F3A47")
    paw(Place(n, 50, 50, 1), u + (2 if u < 50 else -2), v + 17, 5, "#3F3A47")
panda(n, x=50, y=44, s=0.82, eyes="closed", mouth="w", shape="loaf", arms=("none", "none"), legs="none")
leaf(n, 86, 66, -30)
zzz(n, 80, 10, 0.75)
n = pandapack("pandaBaby", "Piggyback", "おんぶパンダ", "업힌 아기 판다", "A parent panda carrying a baby panda on its back, the baby peeking over its shoulder.")
panda(n, x=44, y=60, s=0.76, eyes="open", mouth="w")
panda(n, x=64, y=34, s=0.42, eyes="happy", mouth="w", arms=("front", "front"), legs="none")
n = pandapack("pandaPeek", "Peekaboo panda", "ひょっこりパンダ", "빼꼼 판다", "A panda peeking over a ledge in the theme colour.")
panda(n, x=50, y=60, s=1.0, arms=("none", "none"), legs="none")
ledge(n, "popL")
n = pandapack("pandaWave", "Hi panda", "やあパンダ", "안녕 판다", "A panda waving one paw hello.")
panda(n, x=46, y=52, s=0.84, eyes="happy", mouth="open", arms=("rest", "wave"), alt_arms=("rest", "waveBent"))
n = pandapack("pandaSing", "Panda sings", "うたうパンダ", "노래하는 판다", "A panda in periwinkle headphones singing, blue notes floating.")
panda(n, x=48, y=54, s=0.84, eyes="happy", mouth="open", arms=("front", "front"), phones=True)
bnote(n, 88, 18, 0.6, None, True)
bnote(n, 12, 28, 0.45)
n = pandapack("pandaDance", "Dancing panda", "おどるパンダ", "춤추는 판다", "A panda dancing on its feet, paws up then out.")
q = panda(n, x=50, y=56, s=0.8, eyes="happy", mouth="open", arms=("up", "up"), legs="stand", alt_arms=("out", "high"))
dashes(q, n)
bnote(n, 88, 76, 0.45)
n = pandapack("pandaBao", "Bao time", "肉まんパンダ", "찐빵 판다", "A panda holding a big steamed bao bun, steam rising.")
q = panda(n, x=50, y=54, s=0.84, eyes="happy", mouth="chew", arms=("front", "front"))
q.shape("#FFF8EE", BO, 2.4, P("M 30 80 Q 28 64 50 62 Q 72 64 70 80 Q 50 86 30 80 Z"))
q.line("#E8DCCB", 1.6, P("M 50 63 L 47 70 M 50 63 L 53 70 M 50 63 L 42 68 M 50 63 L 58 68"))
paw(q, 32, 74, 5.2, "#3F3A47")
paw(q, 68, 74, 5.2, "#3F3A47")
with tagged(n, "fx"):
    n.line("#C9C3D6", 2.2, P("M 44 30 Q 40 24 44 18 Q 48 12 44 6"))
    n.line("#C9C3D6", 2.2, P("M 56 30 Q 52 24 56 18"))
n = pandapack("pandaBoba", "Boba panda", "タピオカパンダ", "버블티 판다", "A panda sipping a boba tea with a straw in the theme colour.")
q = panda(n, x=46, y=54, s=0.84, eyes="happy", mouth="w", arms=("rest", "front"))
q.line(BO, 4.6, P("M 66 52 L 72 34"))
q.line("pop", 2.6, P("M 66 52 L 72 34"))
q.shape("#FFFFFFB8", BO, 2, P("M 56 54 L 76 54 L 73 82 Q 66 84 59 82 Z"))
q.fill("#E8C9A0", P("M 57.4 62 L 74.6 62 L 73 81 Q 66 83 59 81 Z"))
for (u, v) in ((61, 77), (66, 79), (71, 77), (63, 72), (69, 72)):
    q.fill("#4A3540", ell(u, v, 1.8, 1.8))
q.shape("popL", BO, 1.8, ell(66, 54, 10.4, 2.6))
paw(q, 60, 70, 5.2, "#3F3A47")
n = pandapack("pandaLantern", "Lantern night", "ちょうちんパンダ", "등불 판다", "A panda under a swaying red paper lantern, eyes sparkling.")
for tag, rr in (("!alt", 0), ("alt", 10)):
    with tagged(n, tag):
        lant = Place(n, 50, 50, 1)
        lant.line(BO, 1.6, rot_about(P("M 50 -2 L 50 8"), 50, -2, rr))
        lant.shape("#E8504F", BO, 2.2, rot_about(P("M 40 10 L 60 10 Q 70 18 60 26 L 40 26 Q 30 18 40 10 Z"), 50, -2, rr))
        lant.line("#B83A3A", 1.2, rot_about(P("M 44 10 Q 40 18 44 26 M 56 10 Q 60 18 56 26 M 50 10 L 50 26"), 50, -2, rr))
        lant.shape("#FFD24A", BO, 1.4, rot_about(P("M 44 26 L 56 26 L 56 29 L 44 29 Z"), 50, -2, rr))
        lant.shape("#FFD24A", BO, 1.4, rot_about(P("M 44 8 L 56 8 L 56 10 L 44 10 Z"), 50, -2, rr))
panda(n, x=50, y=62, s=0.72, eyes="happy", mouth="open", arms=("rest", "rest"))
bsparkles(n, ((16, 30, 4, "#FFD24A"), (86, 36, 3.4, "#FFD24A")))
n = pandapack("pandaPino", "Panda and Pino", "パンダとピノ", "판다와 피노", "A panda with Pino the budgie perched on its head, both happy.")
panda(n, x=50, y=62, s=0.74, eyes="happy", mouth="w")
budgie(n, "lutino", 50, 19, 0.3, eyes="happy", beak="open")
bnote(n, 86, 20, 0.45)
n = pandapack("redSit", "Red panda", "レッサーパンダ", "레서판다", "A red panda sitting with its ringed tail curled beside it.")
panda(n, "red", x=46, y=52, s=0.84, tail=True)
n = pandapack("redDumpling", "Dumpling snack", "しょうろんぽうレッサー", "만두 레서판다", "A red panda holding a soup dumpling, about to take a bite, steam rising.")
q = panda(n, "red", x=50, y=54, s=0.84, eyes="happy", mouth="chew", arms=("front", "front"), tail=True)
q.shape("#FFF8EE", BO, 2.2, P("M 36 80 Q 34 68 50 64 Q 66 68 64 80 Q 50 84 36 80 Z"))
q.line("#E8DCCB", 1.4, P("M 50 64 L 44 72 M 50 64 L 50 73 M 50 64 L 56 72"))
q.shape("#FFF8EE", BO, 1.6, ell(50, 63.6, 2.4, 1.8))
paw(q, 36, 74, 5, "#5A3A33")
paw(q, 64, 74, 5, "#5A3A33")
with tagged(n, "fx"):
    n.line("#C9C3D6", 2.2, P("M 46 30 Q 42 24 46 18 Q 50 12 46 6"))

n = pandapack("pandaRamen", "Ramen slurp", "ラーメンパンダ", "라멘 판다",
              "A panda happily slurping ramen: noodles lifted on chopsticks from a big bowl with a soft-boiled egg, "
              "nori and a narutomaki slice, steam curling up.")
q = panda(n, x=50, y=48, s=0.8, eyes="happy", mouth="chew", arms=("front", "mic"))
bowl = P("M 14 70 L 86 70 Q 84 98 50 98 Q 16 98 14 70 Z")
n.shape("popL", BO, 2.4, bowl)
n.line("pop", 2.2, P("M 18 82 Q 50 88 82 82"))
n.shape("#F2C27B", BO, 2, ell(50, 70, 36, 6))
for xx in (24, 32, 40, 58, 66, 76):
    n.line("#FFF1C2", 2, P("M", xx - 3, 70, "Q", xx, 67, xx + 3, 70))
n.shape("#2F3B3A", BO, 1.6, P("M 64 70 L 66 58 L 74 59 L 73 70 Z"))
n.shape("#FFFFFF", BO, 1.6, ell(32, 68, 6.4, 4.4))
n.fill("#FFC23D", ell(32, 68, 3, 2.2))
n.shape("#FFFFFF", BO, 1.4, ell(50, 69, 4.6, 2.8))
n.line("#FF8FB0", 1.2, P("M 48 69 Q 50 67.4 52 69 Q 50 70.6 48.6 69.4"))
for tag, wob in (("!alt", 0), ("alt", 1.6)):
    with tagged(n, tag):
        for dx in (-2, 0, 2):
            n.line("#FFF1C2", 1.6, P("M", 50 + dx, 66, "Q", 50 + dx + wob * 2, 60, 50 + dx - wob, 54, "Q", 50 + dx + wob, 50, 50 + dx, 47))
n.line("#C99A6A", 2, P("M 70 34 L 52 62"))
n.line("#C99A6A", 2, P("M 74 36 L 55 63"))
paw(Place(n, 50, 48, 0.8), 66, 50, 5, "#3F3A47")
with tagged(n, "fx"):
    n.line("#D9D3E6", 2.2, P("M 22 58 Q 18 52 22 46 Q 26 40 22 34"))
    n.line("#D9D3E6", 2.2, P("M 84 60 Q 80 54 84 48"))
n = pandapack("pandaBiryani", "Biryani feast", "ビリヤニパンダ", "비리야니 판다",
              "A delighted panda with a handi pot of fragrant biryani: saffron-yellow and white rice, a drumstick, "
              "mint leaves and a lemon wedge, a spoon in its paw and steam rising.")
q = panda(n, x=48, y=46, s=0.78, eyes="happy", mouth="open", arms=("front", "mic"))
n.shape("#C9824A", BO, 2.4, P("M 18 74 Q 16 98 50 98 Q 84 98 82 74 Z"))
n.line("#E0A06A", 2, P("M 22 84 Q 50 90 78 84"))
n.shape("#B06C38", BO, 2.2, ell(50, 74, 34, 6))
n.shape("#FFF6E0", BO, 2, P("M 20 74 Q 26 60 50 58 Q 74 60 80 74 Q 50 80 20 74 Z"))
import random as _r
_rng = _r.Random(42)
for _ in range(46):
    u, v = _rng.uniform(25, 75), _rng.uniform(62, 75)
    if (u - 50) ** 2 / 26 ** 2 + (v - 70) ** 2 / 10 ** 2 > 1:
        continue
    c_ = _rng.choice(["#FFC93C", "#FFB627", "#FFE08A", "#FFFFFF", "#FFFFFF"])
    n.shape(c_, "#E8D9B8", 0.5, rot_about(ell(u, v, 2, 0.9), u, v, _rng.uniform(-50, 50)))
n.shape("#B5652E", BO, 1.6, ell(64, 64, 6, 4))
n.shape("#FFF8EE", BO, 1.4, P("M 69 62 L 76 58 L 78 60 L 71 65 Z"))
n.shape("#FFF8EE", BO, 1.2, ell(77, 58, 1.8, 1.8))
for (u, v, r) in ((30, 64, 20), (36, 61, -30), (56, 60, 10)):
    n.shape("#5FBF6A", BO, 1.2, rot_about(P("M", u, v, "Q", u + 3, v - 3, u + 6, v, "Q", u + 3, v + 3, u, v, "Z"), u, v, r))
n.shape("#FFE45C", BO, 1.6, P("M 44 70 L 54 70 Q 49 64 44 70 Z"))
q.line(BO, 3.6, P("M 60 63 L 70 46"))
q.line("#C9C9D6", 2, P("M 60 63 L 70 46"))
q.shape("#C9C9D6", BO, 1.6, ell(72, 42, 4.4, 5.6))
q.fill("#FFE08A", ell(72, 41, 2.6, 2))
paw(q, 60, 63, 5.4, "#3F3A47")
with tagged(n, "fx"):
    n.line("#D9D3E6", 2.2, P("M 26 56 Q 22 50 26 44 Q 30 38 26 32"))
    n.line("#D9D3E6", 2.2, P("M 86 58 Q 82 52 86 46"))
bsparkles(n, ((12, 18, 4, "#FFD24A"), (90, 20, 3.4, "popL")))

MOTIONS.update({
    ("pandas", "pandaRamen"): "bob", ("pandas", "pandaBiryani"): "bounce",
    ("pandas", "pandaRoll"): "spin", ("pandas", "pandaHug"): "wobble", ("pandas", "pandaBranch"): "breathe",
    ("pandas", "pandaDance"): "bounce", ("pandas", "pandaLantern"): "float", ("pandas", "pandaBaby"): "bob",
    ("pandas", "redSit"): "squish",
})

MOTIONS.update({("pino", "pinoCheer"): "bounce", ("pino", "pinoSleep"): "breathe", ("pino", "pinoSurprised"): "wiggle",
                ("pino", "pinoCamera"): "bob", ("pino", "pinoSing"): "bob"})
for x in ART:
    if x.pack in ("pino", "bears", "cats", "dogs", "bunnies", "pandas"):
        x.motion = "bob"
    if x.pack == "budgies":
        if "Fly" in x.key or x.key == "rainbow" or x.key == "pinkBadge":
            x.motion = "flutter"
        elif "Sleep" in x.key:
            x.motion = "breathe"
    x.motion = MOTIONS.get((x.pack, x.key), x.motion)

# ---------------------------------------------------------------------------------------------------------------
# Output

SWIFT = "ios/PirikuraApp/Purikura/StickerArtData.swift"


def swift_string(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def write_swift(root):
    lines = ["// Generated by design/sticker-art/stickerart.py. Edit the script, not this file.",
             "// Original Pirikura art: drawing ops on a 100 x 100 canvas, read by StickerArt.", "",
             "extension StickerArt {"]
    for pack in [p for p in ("pino", "bears", "cats", "dogs", "bunnies", "pandas", "vintage", "kawaii", "budgies") if any(x.pack == p for x in ART)]:
        lines.append(f"    static let {pack}Ops: [String: [String]] = [")
        for x in (x for x in ART if x.pack == pack):
            lines.append(f"        // {x.titles[0]}: {x.about}")
            lines.append(f"        {swift_string(x.key)}: [")
            for o in x.ops:
                lines.append(f"            {swift_string(o)},")
            lines.append("        ],")
        lines.append("    ]")
        keys = ", ".join(swift_string(x.key) for x in ART if x.pack == pack)
        lines.append(f"    static let {pack}Order: [String] = [{keys}]")
        lines.append("")
    lines.append("    /// Each drawn sticker's own motion, by \"pack/key\".")
    lines.append("    static let motions: [String: String] = [")
    for x in ART:
        lines.append(f"        {swift_string(x.pack + '/' + x.key)}: {swift_string(x.motion)},")
    lines.append("    ]")
    lines.append("}")
    with open(os.path.join(root, SWIFT), "w") as fh:
        fh.write("\n".join(lines) + "\n")


def strings():
    out = {"en": [], "ja": [], "ko": []}
    for x in ART:
        for k, lang in enumerate(("en", "ja", "ko")):
            out[lang].append(f'"pk.stickers.art.{x.pack}.{x.key}" = "{x.titles[k]}";')
    return out

# ---------------------------------------------------------------------------------------------------------------
# PIL preview (mirrors StickerArt.swift's interpreter)

THEME = {"pop": "#FF4F9A", "pop2": "#8A6CFF"}


def tone(t):
    if t == "-":
        return None
    base = t[:-1] if t.endswith("L") and t[:-1] in THEME else t
    light = base != t
    if base in THEME:
        h = THEME[base]
        r, g, b = int(h[1:3], 16), int(h[3:5], 16), int(h[5:7], 16)
        if light:
            r, g, b = (int(v * 0.55 + 255 * 0.45) for v in (r, g, b))
        return (r, g, b, 255)
    h = t[1:]
    r, g, b = int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16)
    a = int(h[6:8], 16) if len(h) == 8 else 255
    return (r, g, b, a)


def flatten(d):
    toks = re.findall(r"[MLQCZO]|-?\d+(?:\.\d+)?", d)
    subs, cur, closed = [], [], []
    i = 0
    pos = (0, 0)
    def num():
        nonlocal i
        v = float(toks[i]); i += 1
        return v
    while i < len(toks):
        c = toks[i]; i += 1
        if c == "M":
            if cur: subs.append((cur, False))
            pos = (num(), num()); cur = [pos]
        elif c == "L":
            pos = (num(), num()); cur.append(pos)
        elif c == "Q":
            c1 = (num(), num()); p2 = (num(), num()); p0 = pos
            for k in range(1, 17):
                t = k / 16
                cur.append(((1-t)**2*p0[0]+2*(1-t)*t*c1[0]+t*t*p2[0], (1-t)**2*p0[1]+2*(1-t)*t*c1[1]+t*t*p2[1]))
            pos = p2
        elif c == "C":
            c1 = (num(), num()); c2 = (num(), num()); p2 = (num(), num()); p0 = pos
            for k in range(1, 21):
                t = k / 20; u = 1 - t
                cur.append((u**3*p0[0]+3*u*u*t*c1[0]+3*u*t*t*c2[0]+t**3*p2[0], u**3*p0[1]+3*u*u*t*c1[1]+3*u*t*t*c2[1]+t**3*p2[1]))
            pos = p2
        elif c == "Z":
            if cur: subs.append((cur, True)); pos = cur[0]; cur = []
        elif c == "O":
            cx, cy, rx, ry = num(), num(), num(), num()
            if cur: subs.append((cur, False)); cur = []
            subs.append(([(cx + rx * math.cos(2*math.pi*k/48), cy + ry * math.sin(2*math.pi*k/48)) for k in range(48)], True))
    if cur: subs.append((cur, False))
    return subs


def render(x, side=400, active=frozenset(), layer="all"):
    """Mirrors StickerArt.render: `active` parts on, layer "all", "base" (no fx) or "fx" (fx alone)."""
    from PIL import Image, ImageDraw, ImageChops
    S = side * 3
    k = S / 100
    canvas = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    for o in x.ops:
        m = re.match(r"\{(!?)(\w+)\}", o)
        if m:
            o = o[m.end():]
            if m.group(2) == "fx":
                if layer == "base": continue
            else:
                if layer == "fx": continue
                on = (m.group(2) in active) != (m.group(1) == "!")
                if not on: continue
        elif layer == "fx":
            continue
        atop = o.startswith("@")
        head, d = o.lstrip("@").split("|", 1)
        ft, st, w = head.split(" ")
        fill, stroke, w = tone(ft), tone(st), float(w) * k
        layer = Image.new("RGBA", (S, S), (0, 0, 0, 0))
        dr = ImageDraw.Draw(layer)
        subs = flatten(d)
        if fill:
            for pts, _ in subs:
                if len(pts) > 2:
                    dr.polygon([(px * k, py * k) for px, py in pts], fill=fill)
        if stroke and w > 0:
            for pts, closed in subs:
                q = [(px * k, py * k) for px, py in pts]
                if closed: q = q + [q[0]]
                dr.line(q, fill=stroke, width=max(1, int(round(w))), joint="curve")
                for px, py in (q if len(q) < 80 else q[::1]):
                    r = w / 2
                    dr.ellipse((px - r, py - r, px + r, py + r), fill=stroke)
        if atop:
            alpha = ImageChops.multiply(layer.getchannel("A"), canvas.getchannel("A"))
            layer.putalpha(alpha)
        canvas = Image.alpha_composite(canvas, layer)
    return canvas.resize((side, side), Image.LANCZOS)


def preview(out):
    from PIL import Image, ImageDraw
    os.makedirs(out, exist_ok=True)
    for pack in [p for p in ("pino", "bears", "cats", "dogs", "bunnies", "pandas", "vintage", "kawaii", "budgies") if any(x.pack == p for x in ART)]:
        items = [x for x in ART if x.pack == pack]
        cell = 300
        cols = 4
        rows = (len(items) + cols - 1) // cols
        sheet = Image.new("RGBA", (cols * cell, rows * (cell + 24)), (205, 205, 210, 255))
        dr = ImageDraw.Draw(sheet)
        for n, x in enumerate(items):
            img = render(x, cell)
            img.save(os.path.join(out, f"{pack}-{x.key}.png"))
            cx, cy = (n % cols) * cell, (n // cols) * (cell + 24)
            sheet.alpha_composite(img, (cx, cy))
            dr.text((cx + 8, cy + cell + 4), x.titles[0], fill=(0, 0, 0, 255))
        sheet.save(os.path.join(out, f"sheet-{pack}.png"))


# ---------------------------------------------------------------------------------------------------------------
# Animated preview (mirrors StickerMotion in StickerMotion.swift)

LOOP = 2.4


def pose(motion, t):
    def ph(p):
        u = t / p
        return u - math.floor(u)
    tau = 2 * math.pi
    P0 = dict(dx=0, dy=0, sx=1, sy=1, deg=0, grounded=False)
    if motion == "bounce":
        h = math.sin(math.pi * ph(0.8)); q = (1 - h) ** 3 * 0.08
        return {**P0, "dy": -0.14 * h, "sx": 1 + q, "sy": 1 - q, "grounded": True}
    if motion == "wiggle": return {**P0, "deg": 10 * math.sin(tau * ph(0.6))}
    if motion == "spin": return {**P0, "deg": 360 * ph(2.4)}
    if motion == "pulse":
        v = 1 + 0.1 * math.sin(math.pi * ph(0.8)) ** 2
        return {**P0, "sx": v, "sy": v}
    if motion == "float":
        u = ph(2.4); return {**P0, "dy": -0.06 * math.sin(tau * u), "deg": 3 * math.sin(tau * u + 1)}
    if motion == "hose":
        u = ph(0.6); c = math.cos(tau * u)
        return {**P0, "dy": -0.07 * abs(math.sin(math.pi * u)), "sx": 1 + 0.08 * c, "sy": 1 - 0.08 * c, "grounded": True}
    if motion == "squish":
        c = math.sin(tau * ph(1.2)); return {**P0, "sx": 1 + 0.08 * c, "sy": 1 - 0.08 * c, "grounded": True}
    if motion == "wobble": return {**P0, "deg": 8 * math.sin(tau * ph(1.2)), "grounded": True}
    if motion == "twinkle":
        u = ph(1.2); v = 1 + 0.12 * math.sin(tau * u)
        return {**P0, "sx": v, "sy": v, "deg": 12 * math.sin(tau * u + 0.5)}
    if motion == "bob":
        u = ph(1.2); return {**P0, "dy": -0.04 * abs(math.sin(tau * u)), "deg": 6 * math.sin(tau * u), "grounded": True}
    if motion == "flutter":
        u = ph(1.2); return {**P0, "dy": -0.06 * math.sin(tau * u), "deg": 4 * math.sin(tau * u + 1)}
    if motion == "shimmer":
        return P0
    if motion == "breathe":
        c = math.sin(tau * ph(2.4)); return {**P0, "sx": 1 + 0.045 * c, "sy": 1 + 0.03 * c, "grounded": True}
    return P0


def parts(t):
    on = set()
    if t / LOOP - math.floor(t / LOOP) > 0.94: on.add("blink")
    if int(math.floor(t / 0.15)) % 2 == 1: on.add("flap")
    if int(math.floor(t / 0.3)) % 2 == 1: on.add("alt")
    return on


def frame_at(x, t, side):
    from PIL import Image
    big = side * 2
    canvas = Image.new("RGBA", (big, big), (0, 0, 0, 0))
    base = render(x, side, frozenset(parts(t)), "base")
    sprite = Image.new("RGBA", (side, side), (0, 0, 0, 0))
    sprite.alpha_composite(base)
    if any(o.startswith("{fx}") for o in x.ops):
        f = t / 1.2 - math.floor(t / 1.2)
        fx = render(x, side, frozenset(), "fx")
        a = fx.getchannel("A").point(lambda v: int(v * (0.35 + 0.65 * math.sin(math.pi * f))))
        fx.putalpha(a)
        sprite.alpha_composite(fx, (0, int(round(-0.08 * f * side))) if -0.08 * f * side > -side else (0, 0))
    p = pose(x.motion, t)
    w, h = max(1, int(side * p["sx"])), max(1, int(side * p["sy"]))
    img = sprite.resize((w, h), Image.LANCZOS)
    # pivot: bottom centre when grounded, else centre
    pad = Image.new("RGBA", (big, big), (0, 0, 0, 0))
    ox, oy = (big - w) // 2, (big - h) // 2
    if p["grounded"]:
        oy = big // 2 + side // 2 - h
    pad.alpha_composite(img, (ox, oy))
    pivot = (big / 2, big / 2 + side / 2) if p["grounded"] else (big / 2, big / 2)
    pad = pad.rotate(-p["deg"], resample=Image.BICUBIC, center=pivot)
    canvas.alpha_composite(pad, (int(p["dx"] * side), int(p["dy"] * side)))
    return canvas.crop((side // 2 - side // 5, side // 2 - side // 4, side // 2 + side + side // 5, side // 2 + side + side // 8))


def animated_preview(out_path, picks, times=(0, 0.3, 0.6, 0.9, 1.2, 1.5, 1.8, 2.3)):
    from PIL import Image, ImageDraw
    side = 180
    sample = frame_at(picks[0], 0, side)
    cw, ch = sample.size
    label = 150
    sheet = Image.new("RGBA", (label + cw * len(times), (ch + 4) * len(picks) + 24), (232, 230, 236, 255))
    dr = ImageDraw.Draw(sheet)
    for c, t in enumerate(times):
        dr.text((label + c * cw + 8, 6), f"t = {t:.1f} s", fill=(60, 60, 70, 255))
    for r, x in enumerate(picks):
        y = 24 + r * (ch + 4)
        dr.text((8, y + ch // 2 - 12), x.titles[0], fill=(0, 0, 0, 255))
        dr.text((8, y + ch // 2 + 2), x.motion, fill=(110, 90, 160, 255))
        for c, t in enumerate(times):
            sheet.alpha_composite(frame_at(x, t, side), (label + c * cw, y))
    sheet.save(out_path)


# ---------------------------------------------------------------------------------------------------------------
# App icon: Pino centred and big on the kawaii pink gradient, opaque, no text.

def app_icon(path, side=1024):
    from PIL import Image
    icon = Art("appIcon", "icon", "", "", "", "")
    budgie(icon, "lutino", 50, 50, 0.86, fluff=True)
    for (u, v, r) in ((14, 18, 4.6), (86, 14, 3.4), (88, 84, 2.8)):
        icon.fill("#FFFFFFD0", sparkle(u, v, r))
    top, bottom = (0xFF, 0xD6, 0xEC), (0xE8, 0xD4, 0xFF)
    bg = Image.new("RGB", (side, side))
    px = bg.load()
    for y in range(side):
        for x in range(side):
            t = (x + y) / (2 * (side - 1))
            px[x, y] = tuple(int(round(top[k] + (bottom[k] - top[k]) * t)) for k in range(3))
    art_ = render(icon, side)
    out = bg.convert("RGBA")
    out.alpha_composite(art_)
    out.convert("RGB").save(path)


if __name__ == "__main__":
    root = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
    write_swift(root)
    if "--strings" in sys.argv:
        for lang, rows in strings().items():
            print(f"[{lang}]"); print("\n".join(rows))
    if "--preview" in sys.argv:
        preview(sys.argv[sys.argv.index("--preview") + 1])
    if "--icon" in sys.argv:
        app_icon(sys.argv[sys.argv.index("--icon") + 1])
    if "--animated" in sys.argv:
        find = {(x.pack, x.key): x for x in ART}
        picks = [find[k] for k in (("vintage", "pinoWave"), ("vintage", "heart"), ("vintage", "teacup"), ("kawaii", "onigiri"),
                                   ("kawaii", "hearts"), ("kawaii", "sparkles"), ("budgies", "lutinoSing"), ("budgies", "greenFly"),
                                   ("budgies", "lutinoSleep"), ("budgies", "skySit"))]
        animated_preview(sys.argv[sys.argv.index("--animated") + 1], picks)

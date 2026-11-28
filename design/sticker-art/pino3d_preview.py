"""Approximate preview of Pino3D (ios/PirikuraApp/Purikura/Pino3D.swift) without a Mac: the same parts and positions
as ellipsoids, ray traced with the inverted-hull outline. Cones, capsules and boxes are drawn as ellipsoids.
    python3 design/sticker-art/pino3d_preview.py design/sticker-art/preview/pino-3d.png
"""
import math, sys
import numpy as np
from PIL import Image, ImageDraw

def rx(a): c, s = math.cos(a), math.sin(a); return np.array([[1, 0, 0], [0, c, -s], [0, s, c]])
def ry(a): c, s = math.cos(a), math.sin(a); return np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]])
def rz(a): c, s = math.cos(a), math.sin(a); return np.array([[c, -s, 0], [s, c, 0], [0, 0, 1]])
def hexc(h): return np.array([int(h[i:i+2], 16) for i in (0, 2, 4)]) / 255

LEMON, CREAM, WING, BAR, TAIL, INK = hexc("FFE14D"), hexc("FFF4A8"), hexc("FFEC8A"), hexc("E8C23A"), hexc("F5CF3C"), hexc("4A3540")
BLUSH, CHEEK, TOE, BEAK, CERE = hexc("FF9DBB"), hexc("ECE6FF"), hexc("F4A9B4"), hexc("F5B596"), hexc("F7C6A8")

def surface(x, y, lift):
    def z(cx, cy, cz, a, b, c):
        k = 1 - ((x-cx)/a)**2 - ((y-cy)/b)**2
        return cz + c*math.sqrt(k) if k > 0 else -1
    return np.array([x, y, max(z(0, 0, 0, .62, .62*1.06, .62*.9), z(0, .12, .1, .56, .56*.85, .56*.95)) + lift])

def kawaii_eye(at, r, colour=INK):
    """Toon3D.kawaiiEye: a big glossy dot with two highlights (centre, R, radii, colour) tuples."""
    at = np.array(at, float); I = np.eye(3); white = np.array([1, 1, 1])
    out = [(at, I, [r, r*1.12, r*.55], colour)]
    for size, x, y in ((.38, -.3, .38), (.18, .33, -.3)):
        out.append((at + [r*x, r*y, r*.5], I, [r*size, r*size, r*size*.6], white))
    return out

def pino(pose):
    wl, wr, tilt, eyes = {"idle": (0, 0, 0, "open"), "wave": (0, 2.0, .1, "open"), "cheer": (-2.3, 2.3, 0, "happy"),
                         "peace": (-1.5, 0, .24, "happy")}[pose]
    parts = []  # (centre, R, radii, colour, outline)
    def add(c, R, r, col, outline=False): parts.append((np.array(c, float), R, np.array(r, float), col, outline))
    I = np.eye(3)
    add([0, 0, 0], I, [.62, .62*1.06, .62*.9], LEMON)
    add([0, 0, 0], I, [.62*1.035, .62*1.06*1.035, .62*.9*1.035], INK, True)
    add([0, -.5, -.42], rx(-.7), [.1, .17, .03], TAIL)
    for side in (-1, 1):
        for k in (-1, 0, 1):
            add([side*.16 + k*.05, -.66, .2], I, [.048, .038, .058], TOE)
    H = rx(-.08) @ rz(tilt); hp = np.array([0, .1, 0])
    def head(c, R, r, col):
        c = np.array(c, float); add(hp + H @ (c - hp), H @ R, r, col)
    head([0, .12, .1], I, [.56, .56*.85, .56*.95], CREAM)
    for side in (-1, 1):
        x = side*.2
        if eyes == "open":
            for c, R_, r, col in kawaii_eye(surface(x, .2, 0), .082):
                head(c, R_, r, col)
        else:
            for lean in (-1, 1):
                head(surface(x, .2, .01) + [lean*.03, -.012, 0], rz(lean*.95), [.017, .06, .017], INK)
        head(surface(side*.34, .04, -.005), I, [.095, .059, .028], BLUSH*.8 + CREAM*.2)
        head(surface(side*.34, .035, .012), I, [.036, .031, .014], CHEEK)
    head(surface(0, .17, .005), I, [.065, .03, .03], CERE)
    head(surface(0, .06, .035), rx(-.35), [.05, .08, .05], BEAK)
    for side, w in ((-1, wl), (1, wr)):
        W = rz(w); sp = np.array([side*.47, .12, .15])
        def wing(c, R, r, col, o=False): add(sp + W @ np.array(c, float), W @ R, r, col, o)
        wing([side*.03, -.24, 0], rz(side*.18), [.126, .3, .102], WING)
        wing([side*.03, -.24, 0], rz(side*.18), [.126*1.035, .3*1.035, .102*1.035], INK, True)
        for k in range(3):
            wing([side*.035, -.13 - k*.1, .095], I, [.057, .012, .012], BAR)
    return parts

def render(parts, size=420, yaw=-.22):
    Y = ry(yaw)
    img = np.zeros((size, size, 4))
    f = 1/math.tan(math.radians(15)); cam = np.array([0, .05, 3.6])
    ys, xs = np.mgrid[0:size, 0:size]
    d = np.stack([(xs+.5)/size*2-1, -((ys+.5)/size*2-1), -np.full(xs.shape, f)], -1)
    d /= np.linalg.norm(d, axis=-1, keepdims=True)
    best = np.full(xs.shape, np.inf); col = np.zeros(xs.shape + (3,)); hit = np.zeros(xs.shape, bool)
    light = np.array([.36, .42, .83]); light /= np.linalg.norm(light)  # soft, front-ish (kawaii audit)
    for c, R, r, colour, outline in parts:
        Rw = Y @ R; cw = Y @ c
        o = (cam - cw) @ Rw / r; dl = (d @ Rw) / r
        a = (dl*dl).sum(-1); b = 2*(o*dl).sum(-1); cc = (o*o).sum() - 1
        disc = b*b - 4*a*cc
        ok = disc > 0
        sq = np.sqrt(np.where(ok, disc, 0))
        t = np.where(outline, (-b + sq)/(2*a), (-b - sq)/(2*a))
        ok &= t > 0
        closer = ok & (t < best)
        if not closer.any(): continue
        p = (o + dl*t[..., None])  # local unit-sphere point
        n = (p / r) @ Rw.T; n /= np.linalg.norm(n, axis=-1, keepdims=True)
        if outline:
            shade = np.broadcast_to(colour, col.shape)
        else:
            lam = np.clip(n @ light, 0, 1)[..., None]
            spec = np.clip(n @ ((light + [0, 0, 1])/np.linalg.norm(light + [0, 0, 1])), 0, 1)[..., None]**30
            shade = np.clip(colour*(.62 + .48*lam) + .22*spec, 0, 1)
        best = np.where(closer, t, best); col[closer] = shade[closer]; hit |= closer
    img[..., :3] = col; img[..., 3] = hit
    return Image.fromarray((img*255).astype(np.uint8), "RGBA")

def main(path):
    poses = ["idle", "wave", "peace", "cheer"]
    cell = 420
    sheet = Image.new("RGBA", (cell*len(poses), cell+28), (205, 205, 210, 255))
    dr = ImageDraw.Draw(sheet)
    for k, p in enumerate(poses):
        im = render(pino(p), cell)
        sheet.alpha_composite(im, (k*cell, 0))
        dr.text((k*cell + 10, cell + 6), f"Pino 3D · {p}", fill=(0, 0, 0, 255))
    sheet.save(path)

if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "design/sticker-art/preview/pino-3d.png")

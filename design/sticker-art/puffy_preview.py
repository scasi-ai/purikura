"""Preview of 3D (puffy) stickers: a Python port of PirikuraCore's PuffyMesh.inflate plus a small software
renderer, so the inflated art can be checked without a Mac. Usage:
    python3 design/sticker-art/puffy_preview.py design/sticker-art/preview/sheet-3d.png
"""
import math, os, sys
import numpy as np
from PIL import Image, ImageDraw

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import stickerart  # noqa: E402


def inflate(alpha, depth=0.24, back_share=0.55, threshold=110):
    """Same maths as PuffyMesh.inflate. alpha: (H, W) uint8. Returns positions (2N,3), normals, uvs, front, back."""
    H, W = alpha.shape
    inside = alpha > threshold
    if not inside.any():
        return None
    big = 1e18
    d = np.where(inside, big, 0.0)
    def at(r, c):
        return 0.0 if r < 0 or c < 0 or r >= H or c >= W else d[r, c]
    for r in range(H):
        for c in range(W):
            if inside[r, c]:
                d[r, c] = min(d[r, c], at(r, c-1)+1, at(r-1, c)+1, at(r-1, c-1)+4/3, at(r-1, c+1)+4/3)
    for r in range(H-1, -1, -1):
        for c in range(W-1, -1, -1):
            if inside[r, c]:
                d[r, c] = min(d[r, c], at(r, c+1)+1, at(r+1, c)+1, at(r+1, c+1)+4/3, at(r+1, c-1)+4/3)
    dist = np.where(inside, np.maximum(0, d - 0.5), 0)
    deepest = max(0.5, dist.max())
    side = max(W, H)
    radius = max(1.5, min(deepest, side * 0.14))
    t = np.minimum(1, dist / radius)
    h = np.where(dist > 0, 0.72*np.sqrt(1-(1-t)**2) + 0.28*np.sqrt(dist/deepest), 0)
    pad = np.pad(h, 1)
    blur = sum(pad[1+dr:1+dr+H, 1+dc:1+dc+W] for dr in (-1, 0, 1) for dc in (-1, 0, 1)) / 9
    h = np.where(inside, blur, h)
    cell = 2 / side
    zf = h * depth
    zp = np.pad(zf, 1)
    gx = (zp[1:-1, 2:] - zp[1:-1, :-2]) / (2*cell)
    gy = -(zp[2:, 1:-1] - zp[:-2, 1:-1]) / (2*cell)
    rr, cc = np.mgrid[0:H, 0:W]
    x = (cc + 0.5 - W/2) * cell
    y = -(rr + 0.5 - H/2) * cell
    nf = np.stack([-gx, -gy, np.ones_like(gx)], -1); nf /= np.linalg.norm(nf, axis=-1, keepdims=True)
    nb = np.stack([-gx*back_share, -gy*back_share, -np.ones_like(gx)], -1); nb /= np.linalg.norm(nb, axis=-1, keepdims=True)
    pos = np.concatenate([np.stack([x, y, zf], -1).reshape(-1, 3), np.stack([x, y, -zf*back_share], -1).reshape(-1, 3)])
    nor = np.concatenate([nf.reshape(-1, 3), nb.reshape(-1, 3)])
    uv = np.stack([(cc+0.5)/W, (rr+0.5)/H], -1).reshape(-1, 2)
    uv = np.concatenate([uv, uv])
    n = H * W
    front, back = [], []
    for r in range(H-1):
        for c in range(W-1):
            a = r*W+c; b = a+1; e = a+W; f = e+1
            if inside[r, c] or inside[r, c+1] or inside[r+1, c] or inside[r+1, c+1]:
                front += [(a, e, b), (b, e, f)]
                back += [(n+a, n+b, n+e), (n+b, n+f, n+e)]
    return pos, nor, uv, np.array(front), np.array(back)


def rot(pitch, yaw, roll):
    p, y, r = (math.radians(v) for v in (pitch, yaw, -roll))
    Rx = np.array([[1, 0, 0], [0, math.cos(p), -math.sin(p)], [0, math.sin(p), math.cos(p)]])
    Ry = np.array([[math.cos(y), 0, math.sin(y)], [0, 1, 0], [-math.sin(y), 0, math.cos(y)]])
    Rz = np.array([[math.cos(r), -math.sin(r), 0], [math.sin(r), math.cos(r), 0], [0, 0, 1]])
    return Ry @ Rx @ Rz


def draw(tex, mesh, size=300, pitch=10, yaw=-28, roll=0):
    """Z-buffered, textured, lit render (perspective like ThreeDRenderer's 30 degree camera at 3.4)."""
    pos, nor, uv, front, back = mesh
    R = rot(pitch, yaw, roll)
    P = pos @ R.T * 0.85 / np.abs(pos).max()
    N = nor @ R.T
    cam = 3.4; f = 1 / math.tan(math.radians(15))
    zc = cam - P[:, 2]
    sx = (P[:, 0] * f / zc * 0.5 + 0.5) * size
    sy = (-P[:, 1] * f / zc * 0.5 + 0.5) * size
    texa = np.asarray(tex.convert("RGBA"), dtype=np.float32) / 255
    TH, TW = texa.shape[:2]
    out = np.zeros((size, size, 4), np.float32)
    zbuf = np.full((size, size), np.inf)
    light = np.array([0.45, 0.55, 0.7]); light /= np.linalg.norm(light)
    for tris, shade in ((front, 1.0), (back, 0.72)):
        for t in tris:
            xs, ys = sx[t], sy[t]
            x0, x1 = int(max(0, math.floor(xs.min()))), int(min(size-1, math.ceil(xs.max())))
            y0, y1 = int(max(0, math.floor(ys.min()))), int(min(size-1, math.ceil(ys.max())))
            if x1 < x0 or y1 < y0:
                continue
            den = (ys[1]-ys[2])*(xs[0]-xs[2]) + (xs[2]-xs[1])*(ys[0]-ys[2])
            if abs(den) < 1e-9:
                continue
            gxs, gys = np.meshgrid(np.arange(x0, x1+1) + 0.5, np.arange(y0, y1+1) + 0.5)
            w0 = ((ys[1]-ys[2])*(gxs-xs[2]) + (xs[2]-xs[1])*(gys-ys[2])) / den
            w1 = ((ys[2]-ys[0])*(gxs-xs[2]) + (xs[0]-xs[2])*(gys-ys[2])) / den
            w2 = 1 - w0 - w1
            m = (w0 >= -1e-4) & (w1 >= -1e-4) & (w2 >= -1e-4)
            if not m.any():
                continue
            z = w0*zc[t[0]] + w1*zc[t[1]] + w2*zc[t[2]]
            u = w0*uv[t[0], 0] + w1*uv[t[1], 0] + w2*uv[t[2], 0]
            v = w0*uv[t[0], 1] + w1*uv[t[1], 1] + w2*uv[t[2], 1]
            col = texa[np.clip((v*TH).astype(int), 0, TH-1), np.clip((u*TW).astype(int), 0, TW-1)]
            nrm = w0[..., None]*N[t[0]] + w1[..., None]*N[t[1]] + w2[..., None]*N[t[2]]
            nrm /= np.linalg.norm(nrm, axis=-1, keepdims=True) + 1e-9
            if (nrm[..., 2] * 1).mean() < -0.2:
                pass
            lam = np.clip(nrm @ light, 0, 1)
            spec = np.clip(nrm @ (light + np.array([0, 0, 1])) / np.linalg.norm(light + np.array([0, 0, 1])), 0, 1) ** 40
            m &= col[..., 3] >= 0.5  # alpha cut-out, as the SceneKit shader modifier does
            sub = zbuf[y0:y1+1, x0:x1+1]
            m &= z < sub
            rgb = col[..., :3] * shade * (0.42 + 0.68*lam[..., None]) + 0.35*spec[..., None]
            o = out[y0:y1+1, x0:x1+1]
            o[m, :3] = np.clip(rgb[m], 0, 1); o[m, 3] = 1
            sub[m] = z[m]
    return Image.fromarray((out*255).astype(np.uint8), "RGBA")


def main(path):
    picks = [("budgies", None), ("kawaii", None), ("vintage", None)]
    items = []
    for pack in ("vintage", "kawaii", "budgies"):
        art = [x for x in stickerart.ART if x.pack == pack]
        items += art[:4] if pack != "budgies" else art[:4]
    cell = 300
    angles = [(10, -28, 0), (6, 22, -6), (18, -10, 4), (0, 40, 0)]
    cols = 4
    rows = (len(items) + cols - 1) // cols
    sheet = Image.new("RGBA", (cols*cell, rows*(cell+24)), (205, 205, 210, 255))
    dr = ImageDraw.Draw(sheet)
    for k, x in enumerate(items):
        tex = stickerart.render(x, 384)
        small = np.asarray(tex.resize((64, 64), Image.BILINEAR).getchannel("A"))
        mesh = inflate(small)
        img = draw(tex, mesh, cell, *angles[k % len(angles)])
        cx, cy = (k % cols)*cell, (k // cols)*(cell+24)
        shadow = Image.new("RGBA", img.size, (0, 0, 0, 0))
        shadow.putalpha(img.getchannel("A").point(lambda a: int(a*0.28)))
        sheet.alpha_composite(shadow, (cx-8, cy+12))
        sheet.alpha_composite(img, (cx, cy))
        dr.text((cx+8, cy+cell+4), f"{x.pack} · {x.titles[0]} (3D)", fill=(0, 0, 0, 255))
    os.makedirs(os.path.dirname(path), exist_ok=True)
    sheet.save(path)


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "design/sticker-art/preview/sheet-3d.png")

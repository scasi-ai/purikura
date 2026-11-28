"""Approximate preview of Bear3D (ios/PirikuraApp/Purikura/Bear3D.swift): the same parts, positions and euler
angles (SceneKit order: roll, then yaw, then pitch) as ellipsoids, ray traced with ink outlines. Cylinders, boxes,
the headphone band and the notes are approximated with ellipsoids.
    python3 design/sticker-art/bear3d_preview.py design/sticker-art/preview/bear-3d.png
"""
import math, os, sys
import numpy as np
from PIL import Image, ImageDraw
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from pino3d_preview import rx, ry, rz, hexc, render, kawaii_eye  # noqa: E402

FUR, CREAM, INK, BLUSH, BEAN = (0.78, .53, .32), (1, .92, .8), (.24, .16, .14), (1, .6, .68), (.98, .72, .72)
PHONES, CUSHION = (.66, .72, 1), (.49, .55, .84)
NOTES = [(1, .31, .6), (.54, .42, 1), (.24, .78, .7)]
RED, DECK, GREY = (.88, .38, .29), (.23, .21, .31), (.78, .78, .78)

def euler(x=0, y=0, z=0): return rx(x) @ ry(y) @ rz(z)

class Node:
    def __init__(self, pos=(0, 0, 0), R=None, parent=None, scale=1.0):
        self.pos, self.R, self.parent, self.s = np.array(pos, float), (np.eye(3) if R is None else R), parent, scale
    def world(self, p, R=np.eye(3), s=1.0):
        p = self.pos + self.R @ (np.array(p, float)*self.s); R = self.R @ R; s = s*self.s
        return self.parent.world(p, R, s) if self.parent else (p, R, s)

def bear(pose, t=None):
    parts = []
    def ell(node, c, r, col, outline=False, R=np.eye(3)):
        p, Rw, sc = node.world(c, R)
        parts.append((p, Rw, np.array(r, float)*sc, np.array(col, float), False))
        if outline: parts.append((p, Rw, np.array(r, float)*1.04*sc, np.array(INK), True))
    still = t is None; time = 0.12 if still else t
    beat, sway = math.sin(2*math.pi*4*time), math.sin(2*math.pi*2*time)
    armL, armR, tilt, yaw = (0, -.25), (0, .25), .12, 0
    if pose == "bop": armL, armR = (-.2, -2.75), (-.2, 2.75)
    if pose == "sing": armL, armR, tilt = (-.15, -2.3 + .3*sway), (-1.5, -.6), -.08 + .06*sway
    if pose == "dance": armL, armR, tilt = (0, -2.4 + .25*sway), (0, 2.4 + .25*sway), .16*sway
    if pose == "spin": armL, armR, yaw = (0, -1.4), (0, 1.4), (.55 if still else 2*math.pi*time)
    if pose == "guitar": armL, armR = (-1.0, .5), (-.9, -.35 + .2*beat)
    if pose == "dj": armL, armR = (-1.15, .3), (-1.15 + .15*beat, -.3)
    if pose == "dosa": armL, armR = (-.95, .35), (-.95 - .6*.72, -.3 - .25*.72)
    if pose != "dance": tilt += .1*sway
    root = Node(R=euler(y=yaw)); bob = Node((0, .035*abs(beat), 0), parent=root)
    ell(bob, (0, -.32, 0), (.5, .48, .44), FUR, True)
    ell(bob, (0, -.36, .3), (.28, .26, .16), CREAM)
    for side, (ax, az) in ((-1, armL), (1, armR)):
        singer = pose == "sing"
        foot = Node((side*.2, -.88, .1) if singer else (side*.25, -.74, .28), euler(.45 if singer else 0), bob)
        ell(foot, (0, 0, 0), (.17, .13, .2), FUR, True)
        ell(foot, (0, -.02, .19), (.1, .075, .03), CREAM)
        for k, dx in enumerate((-.075, 0, .075)):
            ell(foot, (dx, .085 if k == 1 else .07, .175), (.034, .03, .02), BEAN)
        arm = Node((side*.42, -.12, .05), euler(ax, 0, az), bob)
        ell(arm, (0, -.18, .02), (.13, .24, .13), FUR, True)
        ell(arm, (0, -.33, .1), (.07, .06, .03), CREAM)
    head = Node((0, .36, 0), euler(-.08 - .07*max(0, beat), 0, tilt), bob, 1.07)
    ell(head, (0, 0, 0), (.5, .44, .44), FUR, True)
    ell(head, (0, -.12, .34), (.19, .13, .12), CREAM)
    ell(head, (0, -.07, .455), (.055, .038, .03), INK)
    singer = pose == "sing"
    if singer:
        ell(head, (0, -.175, .44), (.065, .06, .03), (.45, .12, .16))
        ell(head, (0, -.203, .456), (.042, .026, .02), (1, .5, .6))
    else:
        for dx in (-.035, .035):
            ell(head, (dx, -.155, .455), (.03, .012, .01), INK)
    def on_head(x, y, lift):
        k = 1 - (x/.5)**2 - (y/.44)**2
        return (x, y, .44*math.sqrt(max(0, k)) + lift)
    for side in (-1, 1):
        if singer or pose == "dosa":
            e = on_head(side*.19, .06, .008)
            for lean in (-1, 1):
                ell(head, np.add(e, (lean*.028, -.01, 0)), (.016, .056, .016), INK, R=rz(lean*.95))
        else:
            for c, R_, r, col in kawaii_eye(on_head(side*.19, .06, 0), .075):
                ell(head, c, r, col, R=R_)
        ell(head, on_head(side*.3, -.08, -.004), (.08, .05, .025), BLUSH)
        ear = Node((side*.32, .34, .04), parent=head)
        ell(ear, (0, 0, 0), (.15, .15, .09), FUR, True)
        ell(ear, (0, -.005, .07), (.09, .09, .03), CREAM)
        if not singer:
            ell(head, (side*.5, 0, 0), (.05, .15, .15), PHONES)
            ell(head, (side*.44, 0, 0), (.02, .125, .125), CUSHION)
    for k in range(0 if singer else 17):  # band: quad curve (-.5,.02) (0,1) (.5,.02)
        u = k/16; x = -.5*(1-u)**2 + .5*u*u; y = .02*(1-u)**2 + 2*u*(1-u)*1.0 + .02*u*u
        ell(head, (x, y, -.08), (.045, .045, .045), PHONES)
    prop = Node(parent=bob)
    if pose == "dosa":
        import food3d_preview as F
        F.dosa(ell, Node, prop, (0, -.62, .66)); F.utensil(ell, Node, prop, "dosa", (0, -.62, .66), (0, .18, .47))
    if pose == "sing":
        mic = Node((.17, 0, .56), euler(-.4, 0, .5), prop)
        ell(mic, (0, 0, 0), (.036, .13, .036), PHONES); ell(mic, (0, .1, 0), (.05, .0125, .05), CUSHION)
        ell(mic, (0, .16, 0), (.072, .072, .072), (.3, .3, .3))
    if pose == "guitar":
        g = Node((0, -.36, .48), euler(z=-.95), prop)
        ell(g, (0, -.06, 0), (.2, .17, .06), RED, True); ell(g, (0, .15, 0), (.15, .13, .06), RED, True)
        ell(g, (0, .05, .06), (.05, .05, .01), INK); ell(g, (0, .48, .02), (.03, .25, .015), CREAM)
    if pose == "dj":
        ell(prop, (0, -.5, .62), (.475, .07, .21), DECK)
        for side in (-1, 1):
            ell(prop, (side*.23, -.42, .64), (.16, .01, .16), INK)
            ell(prop, (side*.23, -.41, .64), (.05, .012, .05), NOTES[0 if side < 0 else 1])
    notes = Node(parent=root)
    bases = [(-.8, .15), (.78, .5), (-.62, .8)]
    for k in range(3):
        p = [.35, .6, .85][k] if still else (time + bases[k][1]) % 1
        if not still and min(1, 4*p)*min(1, 4*(1-p)) < .3: continue
        n = Node((bases[k][0] + .08*math.sin(2*math.pi*(p + k*.3)), .1 + .85*p, .15), euler(z=.3*math.sin(2*math.pi*(p + k*.2))), notes)
        s = .75
        col = (PHONES, CUSHION, PHONES)[k] if pose == "sing" else NOTES[k]
        if k == 1:  # beamed pair
            for hx, hy in ((-.14, 0), (.17, .07)):
                ell(n, (hx*s, hy*s, 0), (.11*s, .085*s, .03*s), col, R=rz(.35))
            ell(n, (-.06*s, .2*s, 0), (.02*s, .22*s, .03*s), col); ell(n, (.22*s, .27*s, 0), (.02*s, .22*s, .03*s), col)
            ell(n, (.08*s, .43*s, 0), (.17*s, .035*s, .03*s), col, R=rz(.22))
            continue
        ell(n, (0, 0, 0), (.13*s, .1*s, .03*s), col, R=rz(.35))
        ell(n, (.107*s, .24*s, 0), (.022*s, .24*s, .03*s), col)
        ell(n, (.21*s, .34*s, 0), (.03*s, .13*s, .03*s), col, R=rz(.6))
    return parts

def main(path):
    poses = ["sing", "bop", "dance", "spin", "guitar", "dj", "dosa"]
    cell, cols = 380, 3
    rows = (len(poses) + cols - 1)//cols
    sheet = Image.new("RGBA", (cell*cols, rows*(cell + 26)), (205, 205, 210, 255))
    dr = ImageDraw.Draw(sheet)
    for k, p in enumerate(poses):
        parts = bear(p)
        # Fit like ThreeDModels.fit: centre and scale into the frame.
        pts = np.array([c for c, *_ in parts]); centre = (pts.max(0) + pts.min(0))/2
        scale = 0.85 / max(np.linalg.norm(pts - centre, axis=1).max() + .3, 1e-3)
        parts = [((c - centre)*scale, R, r*scale, col, o) for c, R, r, col, o in parts]
        im = render(parts, cell, yaw=-.3)
        x, y = (k % cols)*cell, (k // cols)*(cell + 26)
        sheet.alpha_composite(im, (x, y))
        dr.text((x + 10, y + cell + 6), f"Bear 3D · {p}", fill=(0, 0, 0, 255))
    sheet.save(path)

if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "design/sticker-art/preview/bear-3d.png")

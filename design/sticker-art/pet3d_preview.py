"""Approximate preview of Pet3D (ios/PirikuraApp/Purikura/Pet3D.swift): cats and dogs in their still poses, as
ellipsoids (cones become stacks of shrinking ellipsoids), ray traced with ink outlines.
    python3 design/sticker-art/pet3d_preview.py cat design/sticker-art/preview/cat-3d.png
    python3 design/sticker-art/pet3d_preview.py dog design/sticker-art/preview/dog-3d.png
"""
import math, os, sys
import numpy as np
from PIL import Image, ImageDraw
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from pino3d_preview import rx, ry, rz, render, kawaii_eye  # noqa: E402
from bear3d_preview import Node, euler, INK, PHONES, CUSHION  # noqa: E402

def rgb(r, g, b): return (r, g, b)
PINK, CREAMY, WHITE = rgb(1, .7, .75), rgb(1, .95, .86), rgb(1, .98, .95)
CATNOSE, DOGNOSE = rgb(1, .55, .62), rgb(.2, .14, .13)

def look(coat):
    base = dict(belly=CREAMY, inner=PINK, nose=CATNOSE, bean=PINK, ears=("pointed", 1), muzzle=0, mask=None, tail="wrap",
                patches=[], whiskers=True, ring=False)
    stripe = rgb(.85, .44, .17)
    base["ears"] = ("pointed", 1.25)
    if coat == "cream": base.update(fur=rgb(1, .9, .74), belly=WHITE)
    if coat == "tabby": base.update(fur=rgb(.98, .63, .3), patches=[(True, (0, .4, .06), (.032, .07, .04), stripe), (True, (-.13, .39, .02), (.026, .055, .04), stripe),
        (True, (.13, .39, .02), (.026, .055, .04), stripe), (False, (-.44, -.2, .08), (.05, .03, .16), stripe), (False, (.44, -.2, .08), (.05, .03, .16), stripe),
        (False, (-.43, -.36, .08), (.05, .03, .16), stripe), (False, (.43, -.36, .08), (.05, .03, .16), stripe)])
    if coat == "grey": base.update(fur=rgb(.64, .66, .73), belly=rgb(.92, .92, .95))
    if coat == "tuxedo": base.update(fur=rgb(.22, .21, .26), belly=WHITE, ring=True)
    if coat == "calico": base.update(fur=WHITE, belly=WHITE, patches=[(True, (-.24, .24, .16), (.18, .16, .2), rgb(.97, .6, .27)),
        (True, (.26, .26, .1), (.15, .13, .18), rgb(.27, .24, .24)), (False, (.3, -.12, -.05), (.24, .2, .3), rgb(.97, .6, .27)),
        (False, (-.28, -.42, -.1), (.22, .18, .28), rgb(.27, .24, .24))])
    dog = dict(nose=DOGNOSE, bean=rgb(.45, .3, .26), whiskers=False, patches=[])
    if coat == "shiba": base.update(dog, fur=rgb(.9, .58, .3), inner=CREAMY, ears=("pointed", .95), muzzle=.14, mask=CREAMY, tail="curl",
        patches=[(True, (-.2, -.13, .27), (.15, .11, .14), CREAMY), (True, (.2, -.13, .27), (.15, .11, .14), CREAMY)])
    if coat == "corgi": base.update(dog, fur=rgb(.94, .6, .3), belly=WHITE, inner=rgb(1, .78, .74), ears=("pointed", 1.3), muzzle=.12, mask=WHITE, tail="stub",
        patches=[(True, (-.2, -.13, .27), (.15, .11, .14), WHITE), (True, (.2, -.13, .27), (.15, .11, .14), WHITE), (True, (0, .12, .38), (.04, .16, .06), WHITE)])
    if coat == "golden": base.update(dog, fur=rgb(.96, .77, .43), belly=rgb(1, .9, .7), inner=rgb(.86, .6, .3), ears=("floppy", 1), muzzle=.13, mask=rgb(1, .88, .66), tail="long")
    if coat == "pug": base.update(dog, fur=rgb(.93, .82, .62), belly=rgb(.97, .89, .74), inner=rgb(.25, .2, .2), ears=("floppy", 1), muzzle=.04, mask=rgb(.3, .25, .24), tail="curl", bean=rgb(.4, .3, .27))
    if coat in ("snow", "custard", "smoke", "cocoa", "dutch"):
        fur, belly, ears = {"snow": (WHITE, WHITE, "upright"), "custard": (rgb(1, .91, .72), WHITE, "lop"),
                            "smoke": (rgb(.7, .71, .77), rgb(.93, .93, .96), "upright"), "cocoa": (rgb(.68, .48, .34), CREAMY, "lop"),
                            "dutch": (rgb(.36, .3, .3), WHITE, "upright")}[coat]
        patches = [(True, (0, -.02, .24), (.16, .36, .22), WHITE), (True, (0, -.2, .22), (.26, .15, .22), WHITE),
                   (False, (0, -.06, 0), (.468, .2, .428), WHITE)] if coat == "dutch" else []
        base.update(fur=fur, belly=belly, inner=PINK, nose=rgb(1, .6, .68), bean=PINK, ears=(ears, 1), muzzle=0, mask=None,
                    tail="puff", patches=patches, whiskers=True, bunny=True)
    if coat == "panda":
        black = rgb(.17, .16, .18)
        base.update(fur=WHITE, belly=WHITE, inner=black, nose=black, bean=rgb(.45, .42, .45), ears=("round", 1), muzzle=0, tail="puff",
                    patches=[(False, (0, -.12, 0), (.468, .13, .428), black)], whiskers=False, limbs=black, earc=black, eyepatch=black)
    if coat == "redPanda":
        rust, dark = rgb(.83, .38, .17), rgb(.27, .16, .13)
        base.update(fur=rust, belly=dark, inner=WHITE, nose=dark, bean=rgb(.5, .36, .3), ears=("pointed", 1.05), muzzle=0, tail="long",
                    patches=[(True, (-.16, .21, .31), (.045, .04, .035), WHITE), (True, (.16, .21, .31), (.045, .04, .035), WHITE)],
                    whiskers=False, limbs=dark, cheeks=WHITE, ring=False, tailring=rgb(.62, .26, .11))
    return base

def pet(species, pose, coat):
    L = look(coat); parts = []
    def ell(node, c, r, col, outline=False, R=np.eye(3)):
        p, Rw, sc = node.world(c, R)
        parts.append((p, Rw, np.array(r, float)*sc, np.array(col, float), False))
        if outline: parts.append((p, Rw, np.array(r, float)*1.04*sc, np.array(INK), True))
    def cone(node, c, r0, h, col, outline=False, zs=.55):
        for k in range(9):
            f = k/9; rr = r0*(1 - f*.92)
            ell(node, (c[0], c[1] - h/2 + h*(f + .05), c[2]), (rr, h/9, rr*zs), col, outline)
    bodyAt, bodyScale, bodyTilt, headAt = (0, -.32, 0), (1, 1, 1), 0, (0, .34, 0)
    footY, footZ, feet, arms, armAt = -.74, .28, True, True, (-.12, .05, .4)
    armL, armR, tilt = (0, -.25), (0, .25), 0
    tailRoot, tailAng = (-.15, -.7, -.4), (0, 0, -1.4)
    if pose == "loaf": bodyAt, bodyScale, headAt, feet, arms = (0, -.46, 0), (1.18, .72, 1.15), (0, .1, .12), False, False
    if pose in ("stretch", "bow"):
        bodyAt, bodyScale, bodyTilt, headAt = (0, -.36, -.12), (1, .82, 1.25), .38, (0, .08, .36)
        armAt, armL, armR, footY, footZ = (-.42, .34, .28), (-1.3, -.1), (-1.3, .1), -.66, -.42
        tailRoot, tailAng = (0, -.2, -.6), (-.5, 0, 0)
    if pose == "hop": bodyTilt, armL, armR, footY, footZ = .22, (-.9, -.2), (-.9, .2), -.7, -.05
    if pose == "carrot": armL, armR = (-1.25, .45), (-1.25, -.45)
    if pose == "bamboo": armL, armR = (-1.2, .5), (-1.35, -.55)
    if pose == "hug": armL, armR, tilt = (-1.35, .85), (-1.35, -.85), .18
    if pose == "wave": armR = (-.1, 2.3)
    if pose == "roll": armL, armR = (-.3, -1.1), (-.3, 1.1)
    if pose in ("ramen", "biryani"): armL, armR = (-1.1, .55), (-1.0 - .6*.72, -.35 - .2*.72)
    if pose == "lucky": armR = (-.35, 2.55)
    if pose == "highfive": armR, tilt = (-.6, 2.75), .12
    if pose == "sing": armL, armR, tilt = (-.15, -2.3), (-1.5, -.6), -.08
    if pose == "dance": armL, armR = (0, -2.4), (0, 2.4)
    root = Node(R=ry(.85) if pose in ("stretch", "bow") else None); bob = Node((0, .2 if pose == "hop" else 0, 0), rz(.55) if pose == "roll" else None, root)
    body = Node(bodyAt, rx(bodyTilt), bob); S = np.array(bodyScale, float)
    def bell(c, r, col, o=False): ell(body, np.array(c)*S, np.array(r)*S, col, o)
    bell((0, 0, 0), (.46, .46, .42), L["fur"], True)
    bell((0, -.05, .31), (.27, .27, .15), L["belly"])
    for onh, c, r, col in L["patches"]:
        if not onh: bell((c[0], c[1] + .32, c[2]), r, col)
    paw = L.get("limbs") or (L["belly"] if coat == "tuxedo" else L["fur"])
    for side in (-1, 1):
        if feet:
            lg = .08 if L.get("bunny") else 0
            f = Node((side*.24, footY, footZ), parent=bob)
            ell(f, (0, 0, lg*.5), (.15, .12, .19 + lg), L.get("limbs") or (L["belly"] if coat in ("tuxedo", "dutch") else L["fur"]), True)
            ell(f, (0, -.02, .18 + lg), (.085, .065, .03), L["bean"])
            for k, dx in enumerate((-.065, 0, .065)): ell(f, (dx, .075 if k == 1 else .062, .165 + lg), (.03, .027, .02), L["bean"])
        if arms:
            a = armL if side < 0 else armR
            arm = Node((side*armAt[2], armAt[0], armAt[1]), euler(a[0], 0, a[1]), bob)
            ell(arm, (0, -.17, .02), (.12, .23, .12), L.get("limbs") or L["fur"], True); ell(arm, (0, -.33, .04), (.11, .08, .11), paw)
            ell(arm, (0, -.34, .14), (.05, .04, .02), L["bean"])
    head = Node(headAt, euler(-.08, 0, tilt), bob, 1.07)
    ell(head, (0, 0, 0), (.48, .41, .42), L["fur"], True)
    for onh, c, r, col in L["patches"]:
        if onh: ell(head, c, r, col)
    def on_head(x, y, lift):
        k = 1 - (x/.48)**2 - (y/.41)**2
        return (x, y, .42*math.sqrt(max(0, k)) + lift)
    singing = pose == "sing"; happy = pose in ("sing", "dance", "highfive", "ramen", "biryani")
    if species != "dog":
        for s in (-1, 1): ell(head, (s*.065, -.13, .37), (.085, .065, .06), L.get("cheeks") or L["belly"])
        ell(head, (0, -.085, .425), (.035, .024, .02), L["nose"]); my, mz = -.14, .43
        pass  # (bunny teeth removed: kawaii audit)
    else:
        m = L["muzzle"]; ell(head, (0, -.12, .3 + m*.5), (.17, .12, .09 + m), L["mask"] or L["belly"])
        tip = .3 + m*.5 + .09 + m
        ell(head, (0, -.07, tip - .02), (.06, .042, .035), L["nose"]); my, mz = -.15, tip - .035
        if pose not in ("sing", "ball"): ell(head, (0, my - .05, mz - .005), (.05, .06, .02), (1, .5, .6))
    if singing:
        ell(head, (0, my - .02, mz - .01), (.055, .05, .03), (.45, .12, .16)); ell(head, (0, my - .044, mz + .004), (.036, .022, .02), (1, .5, .6))
    elif pose != "ball":
        for dx in (-.035, .035): ell(head, (dx, my - .005, mz), (.03, .012, .01), INK)
    if L["whiskers"]:
        wc = (.92, .92, .92) if coat == "tuxedo" else INK
        for s in (-1, 1):
            for k, ang in enumerate((-.18, 0, .18)):
                ell(head, (s*.24, -.11 - k*.03, .34), (.1, .006, .006), wc, R=ry(-s*.35) @ rz(ang*s))
    for s in (-1, 1):
        e = on_head(s*.18, .06, 0)
        if L.get("eyepatch"): ell(head, on_head(s*.2, 0, -.012), (.088, .118, .03), L["eyepatch"], R=rz(s*.5))
        if happy:
            for lean in (-1, 1): ell(head, np.add(on_head(s*.18, .06, .008), (lean*.026, -.01, 0)), (.015, .052, .015), (1, 1, 1) if (L["ring"] or L.get("eyepatch")) else INK, R=rz(lean*.95))
        else:
            if L["ring"]: ell(head, np.add(e, (0, 0, -.008)), (.09, .098, .02), L["belly"])
            for c, R_, r, col in kawaii_eye(e, .072): ell(head, c, r, col, R=R_)
        ell(head, on_head(s*.29, -.09, -.004), (.075, .046, .024), (1, .6, .68))
        kind, size = L["ears"]
        if kind == "pointed":
            ear = Node((s*.27, .28, .02), rz(-s*.32), head)
            cone(ear, (0, .1*size, 0), .14*size, .26*size, L["fur"], True)
            cone(ear, (0, .08*size, .04), .085*size, .17*size, L["inner"], zs=.3)
        elif kind == "round":
            ear = Node((s*.32, .32, .02), parent=head); ell(ear, (0, 0, 0), (.14, .14, .09), L.get("earc") or L["fur"], True)
        elif kind == "upright":
            ear = Node((s*.15, .32, 0), rz(-s*.12), head)
            ell(ear, (0, .27, 0), (.09, .3, .06), L["fur"], True); ell(ear, (0, .27, .05), (.05, .22, .02), L["inner"])
        elif kind == "lop":
            ear = Node((s*.3, .26, 0), rz(s*.2), head)
            ell(ear, (s*.05, -.2, .03), (.1, .28, .06), L["fur"], True); ell(ear, (s*.05, -.2, .09), (.055, .2, .02), L["inner"])
        else:
            ear = Node((s*.36, .24, 0), rz(s*.12), head)
            ell(ear, (s*.06, -.16, .02), (.12, .22, .07), L["inner"], True)
        if singing:
            ell(head, (s*.5, 0, 0), (.05, .15, .15), PHONES); ell(head, (s*.44, 0, 0), (.02, .125, .125), CUSHION)
    if singing:
        for k in range(17):
            u = k/16; ell(head, (-.5*(1-u)**2 + .5*u*u, .02*(1-u)**2 + 2*u*(1-u) + .02*u*u, -.08), (.045,)*3, PHONES)
        mic = Node((.16, 0, .54), euler(-.4, 0, .5), bob)
        ell(mic, (0, 0, 0), (.034, .12, .034), PHONES); ell(mic, (0, .15, 0), (.068,)*3, (.3, .3, .3))
    if pose == "ball":
        ell(bob, (headAt[0], headAt[1] - .07 - .17, headAt[2] + (.3 + L["muzzle"]*1.5 + .09 - .02) + .02), (.11,)*3, (1, .36, .42))
    if pose in ("ramen", "biryani"):
        import food3d_preview as F
        dish_at, mouth_at = (0, -.46, .66), (0, .19, .47)
        (F.ramen if pose == "ramen" else F.biryani)(ell, Node, bob, dish_at)
        F.utensil(ell, Node, bob, "chopsticks" if pose == "ramen" else "spoon", dish_at, mouth_at)
    if pose in ("bamboo", "hug"):
        tall = pose == "hug"
        st = Node((.15, -.95, .5), parent=bob) if tall else Node((.2, -.22, .48), euler(-.25, 0, .75), bob)
        for k in range(6 if tall else 3):
            ell(st, (0, .24*(k + .5), 0), (.045, .12, .045), (.45, .76, .36)); ell(st, (0, .24*(k + 1), 0), (.055, .014, .055), (.7, .88, .52))
        top = .24*(6 if tall else 3)
        for k, lean in enumerate((-.7, .6)): ell(st, (lean*.09, top - .02 - k*.08, 0), (.035, .12, .012), (.36, .68, .3), R=rz(-lean))
    if pose == "carrot":
        c = Node((.06, .08, .5), euler(-.2, 0, .6), bob)
        for k in range(6): ell(c, (0, -.14 + k*.05, 0), (.055*(1 - k*.14),)*3, (1, .55, .18))
        for lean in (-.4, 0, .4): ell(c, (lean*.06, -.2, 0), (.018, .065, .018), (.35, .75, .35), R=rz(lean))
    if L.get("bunny") or L["tail"] == "puff":
        ell(bob, (0, -.4, -.45) if pose == "hop" else (0, -.62, -.42), (.13, .12, .12), L["belly"], True)
    # Tail chain
    n, r0, ln = (0, 0, 0) if L["tail"] == "puff" else {"wrap": (7, .065, .15), "curl": (5, .075, .1), "stub": (1, .09, .06), "long": (6, .08, .12)}[L["tail"]]
    if species == "cat": t = Node(tailRoot, euler(*tailAng), bob)
    else:
        t = Node((0, -.15, -.6) if pose in ("stretch", "bow") else (0, -.5, -.38), euler(-.7, 0, .2), bob)
    par = t
    for k in range(n):
        if species == "cat": ang = euler(.12 if pose == "stretch" else .33) if k else np.eye(3)
        else: ang = euler(-.12 if n >= 6 else .6) if k else np.eye(3)
        seg = Node((0, ln if k else 0, 0), ang, par)
        rr = r0*(1 - k*.06)*(1.25 if L.get("tailring") else 1)
        tone = L["tailring"] if L.get("tailring") and k % 2 else L["fur"]
        ell(seg, (0, ln*.5, 0), (rr, ln*.75, rr), tone, True); par = seg
    if L["tail"] in ("wrap", "long"): ell(par, (0, ln*.95, 0), (r0*.8, r0*.9, r0*.8), L["belly"])
    if pose in ("sing", "dance"):
        for k, (bx, p) in enumerate(((-.8, .35), (.78, .6), (-.62, .85))):
            nn = Node((bx, .1 + .85*p, .15), parent=root); s = .7; col = (PHONES, CUSHION, (1, .45, .7))[k]
            ell(nn, (0, 0, 0), (.13*s, .1*s, .03*s), col, R=rz(.35)); ell(nn, (.107*s, .24*s, 0), (.022*s, .24*s, .03*s), col)
            ell(nn, (.21*s, .34*s, 0), (.03*s, .13*s, .03*s), col, R=rz(.6))
    return parts

def sheet(species, path):
    if species == "cat":
        items = [(p, "tabby") for p in ("sit", "lucky", "loaf", "stretch", "sing", "dance")] + [("sit", c) for c in ("cream", "grey", "tuxedo", "calico")]
    elif species == "panda":
        items = [(p, "panda") for p in ("bamboo", "ramen", "biryani", "roll", "hug", "sing", "dance", "wave")] + [(p, "redPanda") for p in ("ramen", "wave")]
    elif species == "bunny":
        items = [(p, "snow") for p in ("sit", "hop", "loaf", "carrot", "sing", "dance")] + [("sit", c) for c in ("custard", "smoke", "cocoa", "dutch")]
    else:
        items = [(p, "shiba") for p in ("sit", "bow", "ball", "highfive", "sing", "dance")] + [("sit", c) for c in ("corgi", "golden", "pug")]
    cell, cols = 300, 5
    rows = (len(items) + cols - 1)//cols
    out = Image.new("RGBA", (cell*cols, rows*(cell + 24)), (205, 205, 210, 255)); dr = ImageDraw.Draw(out)
    for k, (pose, coat) in enumerate(items):
        parts = pet(species, pose, coat)
        pts = np.array([c for c, *_ in parts]); centre = (pts.max(0) + pts.min(0))/2
        scale = .85/(np.linalg.norm(pts - centre, axis=1).max() + .3)
        parts = [((c - centre)*scale, R, r*scale, col, o) for c, R, r, col, o in parts]
        im = render(parts, cell, yaw=-.3)
        x, y = (k % cols)*cell, (k//cols)*(cell + 24)
        out.alpha_composite(im, (x, y)); dr.text((x + 8, y + cell + 5), f"{species} 3D · {pose} · {coat}", fill=(0, 0, 0, 255))
    out.save(path)

if __name__ == "__main__":
    sheet(sys.argv[1], sys.argv[2])

"""Approximate food for the eating-pose previews (mirrors ios/PirikuraApp/Purikura/Food3D.swift with ellipsoids)."""
import math
import numpy as np
from pino3d_preview import rx, rz

WHITE, BROTH, NOODLE, YOLK, NORI, PINK = (1, .97, .95), (.97, .78, .46), (1, .88, .5), (1, .62, .15), (.12, .2, .15), (1, .45, .6)
RICE, SAFFRON, ORANGE, MINT, LEMON, SILVER = (1, .97, .9), (1, .78, .22), (.97, .6, .18), (.3, .72, .4), (1, .88, .25), (.85, .87, .9)
LEAF, DOSA, BROWN, STEEL = (.3, .66, .3), (.95, .72, .35), (.82, .52, .22), (.82, .84, .88)

def lift(t):
    return .72 if t is None else 0

def steam(ell, dish, h, x=0):
    for k, q in enumerate((.3, .55, .8)):
        s = .7 + .8*q
        ell(dish, (x + (k - 1)*.08, .12 + .45*q, 0), (.05*s*.6, .07*s*.6, .05*s*.6), (1, 1, 1))

def ramen(ell, Node, parent, at):
    d = Node(at, parent=parent)
    ell(d, (0, 0, 0), (.3, .12, .3), WHITE, True); ell(d, (0, .02, 0), (.3, .02, .3), PINK)
    ell(d, (0, .09, 0), (.27, .02, .27), BROTH)
    for k in range(7):
        ell(d, (-.12 + k*.035, .1, -.04 + .03*math.sin(k)), (.014, .014, .11), NOODLE, R=rz(.4*math.sin(k*1.7)))
    ell(d, (.12, .11, .08), (.07, .035, .06), (1, 1, 1)); ell(d, (.12, .135, .08), (.035, .02, .03), YOLK)
    ell(d, (-.05, .16, -.18), (.065, .085, .006), NORI, R=rx(-.25))
    ell(d, (-.15, .1, .1), (.05, .008, .05), (1, 1, 1)); ell(d, (-.15, .106, .1), (.026, .008, .026), PINK)
    steam(ell, d, .12)
    return d

def biryani(ell, Node, parent, at):
    d = Node(at, parent=parent)
    ell(d, (0, 0, 0), (.34, .015, .34), (1, .98, .95), True); ell(d, (0, .015, 0), (.35, .012, .35), (.35, .62, .86))
    ell(d, (0, .03, 0), (.23, .14, .22), RICE)
    for x, z, r in ((-.08, .06, .09), (.09, -.05, .08), (.02, .12, .06)):
        ell(d, (x, .12, z), (r, .045, r), SAFFRON)
    tones = [RICE, RICE, SAFFRON, ORANGE]
    for i in range(40):
        r = math.sqrt((i + .5)/40); a = i*2.399963
        ell(d, (.21*r*math.cos(a), .03 + .145*math.sqrt(1 - r*r), .2*r*math.sin(a)), (.02, .009, .009), tones[i % 4], R=rz(a))
    ell(d, (-.02, .18, .02), (.05, .012, .028), MINT)
    ell(d, (.22, .06, .16), (.075, .04, .04), LEMON); ell(d, (.22, .064, .19), (.065, .032, .012), (1, .97, .75))
    steam(ell, d, .16)
    return d

def dosa(ell, Node, parent, at):
    d = Node(at, parent=parent)
    ell(d, (0, 0, 0), (.5, .015, .3), LEAF); ell(d, (0, .014, 0), (.47, .008, .01), (.55, .8, .45))
    for k in range(10):
        f = k/10; r = .13*(1 - f*.92)
        ell(d, (-.08, .24 - .23 + .46*(f + .05), -.04), (r, .03, r), DOSA, True)
    for k in range(3):
        y = -.12 + k*.12
        ell(d, (-.08, .24 + y, -.04), (.13*(.5 - y/.46) + .006, .008, .13*(.5 - y/.46) + .006), BROWN)
    for x, top in ((.27, (.97, .97, .9)), (-.32, (.9, .5, .2))):
        ell(d, (x, .045, .12), (.085, .035, .085), STEEL); ell(d, (x, .08, .12), (.08, .008, .08), top)
    steam(ell, d, .12, -.32)
    return d

def utensil(ell, Node, parent, kind, dish_at, mouth_at, t=None):
    p = .72 if t is None else t
    mix = lambda a, b: a + (b - a)*p
    pos = (mix(dish_at[0] + .12, mouth_at[0] + .08), mix(dish_at[1] + .18, mouth_at[1] - .02), mix(dish_at[2], mouth_at[2] + .08))
    from bear3d_preview import euler
    u = Node(pos, euler(mix(-.2, .25), 0, mix(-.35, .3)), parent)
    if kind == "chopsticks":
        for s in (-1, 1): ell(u, (s*.018, .12, 0), (.011, .2, .011), (.86, .56, .36))
        for k in range(5): ell(u, (-.03 + k*.015, -.1, .005*(k % 2)), (.012, .11, .012), NOODLE)
    elif kind == "spoon":
        ell(u, (0, -.17, 0), (.014, .15, .014), SILVER); ell(u, (0, 0, .02), (.055, .02, .07), SILVER)
        ell(u, (0, .025, .02), (.05, .035, .055), RICE); ell(u, (.015, .045, .03), (.03, .02, .03), SAFFRON)
    else:
        ell(u, (0, 0, 0), (.08, .05, .02), DOSA, R=rz(.4)); ell(u, (.02, -.03, .015), (.03, .02, .012), (.97, .97, .9))

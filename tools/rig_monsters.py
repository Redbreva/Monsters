#!/usr/bin/env python3
"""Animates the monsters from the alien sprite sheet: the figure is cut into layers (body with arms, near leg, far leg),
each bent like a puppet at its joints, so walking feet stay on the floor and a trapped monster has legs that kick.

    python3 tools/rig_monsters.py [--preview DIR]

Reads SampleImages (through convert_sprite_sheets.py) and writes Sources/MonstersApp/MonsterFrames.swift: one WebP
sheet per colour. Needs Pillow, numpy and OpenCV. Coordinates below are in a 960 x 880 picture of the walking monster
(4 x the 240 x 220 canvas the game used), y down; 880 rows are 42 world units.
"""
import base64, io, math, sys
from pathlib import Path
import cv2, numpy as np
from PIL import Image, ImageDraw, ImageFilter
sys.path.insert(0, str(Path(__file__).parent))
import convert_sprite_sheets as cs

OUT = cs.ROOT / "Sources/MonstersApp/MonsterFrames.swift"
WALK, TRAP, CLIMB = 12, 8, 8
SW, SH, TALL = 960, 880, 1280            # working canvas; TALL leaves room for legs below the floor
STRIDE = 368                             # one walking cycle covers this many pixels (16.9 world units)
CW, CH, CT = 176, 168, 244               # sprite cells: 4 px per world unit

def place(img, box):
    k = 4; c, _ = cs.fit(img, (SW, SH), tuple(v * k for v in box)); return c

def layer(img, poly, feather=2):
    m = Image.new("L", img.size, 0); ImageDraw.Draw(m).polygon(poly, fill=255); m = m.filter(ImageFilter.GaussianBlur(feather))
    out = img.copy(); out.putalpha(Image.fromarray((np.asarray(img.getchannel("A"), float) * np.asarray(m, float) / 255).astype(np.uint8))); return out

def rot(a): c, s = math.cos(a), math.sin(a); return np.array([[c, -s], [s, c]])

def seg_dist(P, a, b):
    a, b = np.array(a, float), np.array(b, float); d = b - a; t = np.clip(((P - a) @ d) / max(d @ d, 1e-6), 0, 1)
    return np.linalg.norm(P - (a + t[:, None] * d), axis=1)

def warp(img, W, xf, size=(SW, SH), step=10):
    """Moves each point of img by the blend W(points) -> (n, bones) of the bone transforms xf = [(R, from, to)]."""
    src = np.asarray(img.convert("RGBa"), np.float32); bb = img.getchannel("A").getbbox(); out = np.zeros((size[1], size[0], 4), np.uint8)
    x0, y0, x1, y1 = bb[0] - step, bb[1] - step, bb[2] + step, bb[3] + step
    gx, gy = np.arange(x0, x1 + step, step), np.arange(y0, y1 + step, step); X, Y = np.meshgrid(gx, gy); P = np.stack([X.ravel(), Y.ravel()], 1).astype(float)
    w = W(P); Q = sum(w[:, i:i + 1] * ((P - np.array(a)) @ R.T + np.array(b)) for i, (R, a, b) in enumerate(xf))
    nx, ny = len(gx), len(gy); mx = np.full(size[::-1], -1, np.float32); my = mx.copy()
    for j in range(ny - 1):
        for i in range(nx - 1):
            a = j * nx + i
            for tri in ((a, a + 1, a + nx), (a + 1, a + nx + 1, a + nx)):
                q, p = Q[list(tri)], P[list(tri)]; lo = np.maximum(np.floor(q.min(0)).astype(int), 0); hi = np.minimum(np.ceil(q.max(0)).astype(int) + 1, size)
                if (hi <= lo).any(): continue
                xx, yy = np.meshgrid(np.arange(lo[0], hi[0]), np.arange(lo[1], hi[1])); d = (q[1, 1] - q[2, 1]) * (q[0, 0] - q[2, 0]) + (q[2, 0] - q[1, 0]) * (q[0, 1] - q[2, 1])
                if abs(d) < 1e-6: continue
                u = ((q[1, 1] - q[2, 1]) * (xx - q[2, 0]) + (q[2, 0] - q[1, 0]) * (yy - q[2, 1])) / d; v = ((q[2, 1] - q[0, 1]) * (xx - q[2, 0]) + (q[0, 0] - q[2, 0]) * (yy - q[2, 1])) / d
                k = (u >= -1e-3) & (v >= -1e-3) & (u + v <= 1.001); r = 1 - u - v
                mx[lo[1]:hi[1], lo[0]:hi[0]][k] = (u * p[0, 0] + v * p[1, 0] + r * p[2, 0])[k]; my[lo[1]:hi[1], lo[0]:hi[0]][k] = (u * p[0, 1] + v * p[1, 1] + r * p[2, 1])[k]
    o = cv2.remap(src, mx, my, cv2.INTER_LINEAR, borderMode=cv2.BORDER_CONSTANT, borderValue=(0, 0, 0, 0))
    return Image.fromarray(np.clip(o, 0, 255).astype(np.uint8), "RGBa").convert("RGBA")

class Leg:
    """hip, knee, hock (heel), foot: where the joints are in the picture."""
    def __init__(s, img, poly, hip, knee, hock, foot):
        s.img, s.J = layer(img, poly), [np.array(p, float) for p in (hip, knee, hock, foot)]
        h, k, o, _ = s.J; s.l1, s.l2 = np.linalg.norm(k - h), np.linalg.norm(o - k); s.side = np.sign(np.cross(o - h, k - h))
    def weights(s, P):
        d = np.stack([seg_dist(P, s.J[i], s.J[i + 1]) for i in range(3)], 1) + 4; w = d ** -5; return w / w.sum(1, keepdims=True)
    def draw(s, hip, foot, tilt=0, size=(SW, SH)):
        H, K, O, F = s.J; hip, foot = np.array(hip, float), np.array(foot, float); hock = foot + rot(tilt) @ (O - F)
        least = .88 * np.linalg.norm(O - H)              # never fold up tighter than this: lift the heel back instead
        while np.linalg.norm(hock - hip) < least and tilt > -.9: tilt -= .04; hock = foot + rot(tilt) @ (O - F)
        d = hock - hip; L = np.linalg.norm(d); lim = (s.l1 + s.l2) * .985
        if L > lim: hock = hip + d / L * lim; d = hock - hip; L = lim
        L = max(L, abs(s.l1 - s.l2) + 3); a = (s.l1 ** 2 - s.l2 ** 2 + L * L) / (2 * L); h = math.sqrt(max(0, s.l1 ** 2 - a * a)); n = d / np.linalg.norm(d)
        knee = hip + n * a + np.array([-n[1], n[0]]) * h * s.side
        ang = lambda p, q, P, Q: math.atan2(*(q - p)[::-1]) - math.atan2(*(Q - P)[::-1])
        return warp(s.img, s.weights, [(rot(ang(hip, knee, H, K)), H, hip), (rot(ang(knee, hock, K, O)), K, knee), (rot(tilt), O, hock)], size)

smooth = lambda x, a, b: (lambda t: t * t * (3 - 2 * t))(np.clip((x - a) / (b - a), 0, 1))

def sources():
    al = Image.open(cs.SHEET_ALIEN); cell = lambda c, r: cs.key_out(cs.cell(al, c, r, inset=12))
    walk = place(cell(0, 0), (28, 14, 213, 210)); trapped = place(cs.cut_painted_hole(cell(0, 1)), (16, 14, 224, 216)); return walk, trapped

NEAR = [(318, 520), (360, 510), (412, 545), (434, 590), (428, 640), (414, 700), (380, 742), (302, 738), (292, 770), (352, 778), (362, 856), (196, 856), (203, 730), (240, 652), (258, 624), (290, 632), (306, 640), (306, 590)]
FAR = [(505, 604), (560, 566), (606, 520), (642, 560), (694, 596), (690, 664), (604, 702), (604, 730), (766, 796), (766, 856), (556, 856), (516, 690), (556, 654), (560, 636), (536, 618)]

def build():
    walk, trapped = sources()
    near = Leg(walk, NEAR, (372, 565), (345, 705), (262, 655), (285, 815)); far = Leg(walk, FAR, (560, 585), (655, 625), (548, 690), (655, 810))
    # the body: everything but the legs, keeping a round stump at the near hip so a swinging thigh never opens a gap
    a = np.asarray(walk.getchannel("A"), float); m = Image.new("L", walk.size, 0); d = ImageDraw.Draw(m); d.polygon(NEAR, fill=255); d.ellipse((330, 515, 420, 605), fill=0); d.polygon(FAR, fill=255)
    m = np.asarray(m.filter(ImageFilter.GaussianBlur(1.5)), float) / 255; body = walk.copy(); body.putalpha(Image.fromarray((a * (1 - m)).astype(np.uint8)))
    def arms(P):
        x, y = P[:, 0], P[:, 1]; n = (1 - smooth(x, 215, 300)) * smooth(y, 300, 350); f = smooth(x, 655, 715) * smooth(y, 330, 390); return np.stack([1 - n - f, n, f], 1)
    def pose(ph, crouch=0, still=False):
        out = Image.new("RGBA", (SW, SH)); w = 2 * math.pi * ph
        bob = crouch if still else 9 * math.cos(2 * w) - 6; lean = 0 if still else .02 * math.sin(2 * w); c = np.array([460, 560.]); to = c + [0, bob]
        def foot(leg, cx, p):
            y = leg.J[3][1]
            if still: return (leg.J[3], 0)
            p %= 1; R = STRIDE / 4
            if p < .5: return ((cx + R - 4 * R * p, y), 0)
            t = (p - .5) * 2; e = t * t * (3 - 2 * t); return ((cx - R + 2 * R * e, y - 62 * math.sin(math.pi * t)), .5 * math.sin(math.pi * t) * (1 - t))
        hip = lambda leg: rot(lean) @ (leg.J[0] - c) + to
        f, t = foot(far, 628, ph + .5); out.alpha_composite(far.draw(hip(far) + (-24, -8), f, t))
        s = math.sin(w); sw = lambda p, a: (rot(lean + a), p, rot(lean) @ (np.array(p, float) - c) + to); k = 0 if still else 1
        out.alpha_composite(warp(body, arms, [(rot(lean), c, to), sw((310, 335), .16 * s * k), sw((665, 400), .15 * s * k)]))
        f, t = foot(near, 305, ph); out.alpha_composite(near.draw(hip(near), f, t)); return out
    # trapped, facing us: round off the flat cut at the waist and hang a pair of legs below it
    tb = trapped.copy(); r = Image.new("L", tb.size, 0); q = ImageDraw.Draw(r); q.rectangle((0, 0, SW, 700), fill=255); q.ellipse((268, 480, 692, 858), fill=255); r = r.filter(ImageFilter.GaussianBlur(2))
    tb.putalpha(Image.fromarray((np.asarray(tb.getchannel("A"), float) * np.asarray(r, float) / 255).astype(np.uint8)))
    # from behind, for the ladder: a plated shell painted over the face, lit from the upper left like the art
    yy, xx = np.mgrid[0:SH, 0:SW].astype(float); u, v = (xx - 480) / 206, (yy - 545) / 305; rr = u * u + v * v; nz = np.sqrt(np.clip(1 - rr, 0, 1))
    lit = np.clip(-.42 * u - .5 * v + .76 * nz, 0, 1); g = .20 + .85 * lit ** 1.2; line = np.zeros_like(g)
    line = np.maximum(line, np.exp(-((xx - 480) / 5) ** 2) * (v > -.62))                                   # the seam down the middle
    for c0 in (-.62, -.22, .18, .56): line = np.maximum(line, np.exp(-((v - c0 - .20 * (1 - np.abs(u)) ** 1.0 + .16) / .016) ** 2))
    g = g * (1 - .78 * line); sp = np.clip(-.36 * u - .55 * v + .75 * nz, 0, 1) ** 26 * .55 * (1 - line)
    sh_ = np.stack([np.clip(178 * g + 255 * sp, 0, 255), np.clip(26 * g + 225 * sp, 0, 255), np.clip(36 * g + 225 * sp, 0, 255)], 2)
    k = (1 - smooth(rr, .93, 1.0))[..., None]; ba = np.asarray(tb, float).copy(); ba[..., :3] = ba[..., :3] * (1 - k) + sh_ * k; back = Image.fromarray(ba.astype(np.uint8), "RGBA")
    # his forearms from behind: the trapped arms show their palms, so swap in the walking arm (the back of the hand),
    # turned upright; the thumbs still point inwards
    arm = layer(walk, [(150, 338), (172, 338), (181, 364), (206, 362), (218, 385), (237, 405), (237, 445), (214, 497), (278, 520), (278, 606), (236, 618), (236, 670), (110, 670), (110, 380)], 1.5)
    k_ = 1.2; arm = arm.transform((SW, TALL), Image.AFFINE, (1 / k_, 0, 168 - 128 / k_, 0, -1 / k_, 500 + 315 / k_), Image.BICUBIC)
    old = [(0, 0), (255, 0), (255, 310), (190, 340), (190, 430), (172, 446), (150, 478), (100, 484), (92, 522), (0, 545)]
    e = Image.new("L", back.size, 255); q = ImageDraw.Draw(e); q.polygon(old, fill=0); q.polygon([(960 - x, y) for x, y in old], fill=0); e = e.filter(ImageFilter.GaussianBlur(1.5))
    back.putalpha(Image.fromarray((np.asarray(back.getchannel("A"), float) * np.asarray(e, float) / 255).astype(np.uint8)))
    forearms = (arm, arm.transpose(Image.FLIP_LEFT_RIGHT))
    # his legs from behind: the shin comes straight down and ends in a heel, the toes hidden in front of it
    rear = Leg(walk, FAR[:7] + [(604, 730), (642, 742), (577, 802)] + FAR[11:], (560, 585), (655, 625), (548, 690), (607, 770))
    def solid(img, pts, r, tone=1.0, base=(178, 26, 36), seams=()):
        """Paints a rounded solid with this outline (a smooth closed curve), lit like the shell."""
        n = len(pts); P = np.array(pts, float); c = []
        for i in range(n):
            a, b, c_, d_ = P[i - 1], P[i], P[(i + 1) % n], P[(i + 2) % n]
            for t in np.linspace(0, 1, 12, endpoint=False): c.append(tuple(.5 * (2 * b + (c_ - a) * t + (2 * a - 5 * b + 4 * c_ - d_) * t * t + (3 * b - a - 3 * c_ + d_) * t ** 3)))
        m = Image.new("L", img.size, 0); ImageDraw.Draw(m).polygon(c, fill=255); M = np.asarray(m)
        dt = np.clip(cv2.distanceTransform(M, cv2.DIST_L2, 5) / r, 0, 1); h = cv2.GaussianBlur((np.sqrt(1 - (1 - dt) ** 2) * r).astype(np.float32), (0, 0), 3)
        gy, gx = np.gradient(h); nz = 1 / np.sqrt(1 + gx * gx + gy * gy); dot = lambda a, b, c: np.clip((-a * -gx - b * -gy) * nz + c * nz, 0, 1)
        g = (.22 + .85 * dot(.42, .5, .76) ** 1.2) * (.3 + .7 * smooth(dt, .02, .3)) * tone; s = dot(.36, .55, .75) ** 24 * .5 * tone
        if seams:
            l = Image.new("L", img.size, 0); q = ImageDraw.Draw(l)
            for ln in seams: q.line(ln, fill=255, width=6, joint="curve")
            g = g * (1 - .75 * np.asarray(l.filter(ImageFilter.GaussianBlur(1.5)), float) / 255)
        A_ = np.asarray(m.filter(ImageFilter.GaussianBlur(1.5)), float); px = np.stack([b * g + 215 * s for b in base] + [A_], 2)
        img.alpha_composite(Image.fromarray(np.clip(px, 0, 255).astype(np.uint8), "RGBA"))
    def rear_leg(p):
        L = Image.new("RGBA", (SW, TALL)); up = 62 * (.5 + .5 * math.sin(p)); x, y = 592, 1034 - up; at = lambda *q: [(x + a, y + b) for a, b in q]
        for s in (-1, 1):                                                             # the toes, mostly hidden, spread beyond the heel
            solid(L, at((s * 58, 34), (s * 84, 36), (s * 100, 54), (s * 78, 52), (s * 58, 52)), 9, 1.0, (196, 164, 96))
            solid(L, at((s * 8, 12), (s * 38, 12), (s * 68, 28), (s * 74, 46), (s * 60, 58), (s * 8, 58)), 20, .72)
        L.alpha_composite(rear.draw((562, 790 - .7 * up), (x, y), .635, (SW, TALL)))
        solid(L, at((-20, -52), (0, -60), (20, -52), (24, -20), (36, 16), (40, 44), (24, 62), (0, 66), (-24, 62), (-40, 44), (-36, 16), (-24, -20)), 34, .95, seams=[at((-36, 22), (-16, 32), (0, 35), (16, 32), (36, 22))])
        return L
    def front(ph, kick, climb=False):
        out = Image.new("RGBA", (SW, TALL)); w = 2 * math.pi * ph
        for sd in (-1, 1):
            p = w + (0 if sd < 0 else math.pi); L = Image.new("RGBA", (SW, TALL)); hx = 480 + 78
            if climb: L = rear_leg(p)
            else: L.alpha_composite(far.draw((hx, 790), (hx + 88 + 34 * math.cos(p) * kick, 1072 - 62 * (.5 + .5 * math.sin(p)) * kick), .25 * math.sin(p) * kick, (SW, TALL)))
            if sd < 0: L = L.transpose(Image.FLIP_LEFT_RIGHT)
            out.alpha_composite(L)
        def aw(P):
            x, y = P[:, 0], P[:, 1]; up = 1 - smooth(y, 470, 560); l = (1 - smooth(x, 190, 285)) * up; r_ = smooth(x, 675, 770) * up; return np.stack([1 - l - r_, l, r_], 1)
        if climb: A = [(rot(.2), (270, 480), (270, 480 + 29 * (1 + math.sin(w)))), (rot(-.2), (690, 480), (690, 480 + 29 * (1 - math.sin(w))))]   # hands in towards the rails
        else: A = [(rot(.13 * math.sin(w)), (270, 480), (270, 480)), (rot(-.13 * math.sin(w + 1.3)), (690, 480), (690, 480))]
        out.alpha_composite(warp(back if climb else tb, aw, [(rot(0), (0, 0), (0, 0))] + A, (SW, TALL)))
        if climb:
            for f, t in zip(forearms, A): out.alpha_composite(warp(f, lambda P: np.ones((len(P), 1)), [t], (SW, TALL)))
        return out
    F = {"walk": [pose(i / WALK) for i in range(WALK)], "stun": [pose(0, 46, True)], "trap": [front(i / TRAP, 1) for i in range(TRAP)], "climb": [front(i / CLIMB, 1, True) for i in range(CLIMB)]}
    return F

def small(im): return im.convert("RGBa").resize((CW, CH if im.height == SH else CT), Image.LANCZOS).convert("RGBA")

if __name__ == "__main__":
    big = build(); ICON = big["trap"][1:2]; F = {k: [small(i) for i in v] for k, v in big.items()}
    if "--preview" in sys.argv:
        d = Path(sys.argv[sys.argv.index("--preview") + 1]); d.mkdir(parents=True, exist_ok=True); n = max(map(len, F.values()))
        sh = Image.new("RGB", (CW * n, CT * len(F)), (70, 90, 120))
        for r, v in enumerate(F.values()):
            for i, im in enumerate(v): sh.paste(im, (i * CW, r * CT), im)
        sh.save(d / "rig.png")
        for k, i in (("walk", 0), ("walk", 2), ("walk", 4), ("walk", 6), ("walk", 8), ("walk", 10), ("climb", 1), ("climb", 5), ("trap", 1)): F[k][i].save(d / f"{k}{i}.png")
    tiers = {"red": lambda i: i, "green": lambda i: cs.hue_shift(i, 0.36, 0.9, 0.95), "blue": lambda i: cs.hue_shift(i, 0.61, 0.95, 1.05)}
    rows = list(F.items()); n = max(len(v) for v in F.values()); H = sum(v[0].height for _, v in rows)
    L = ["// Generated by tools/rig_monsters.py. Do not edit by hand.", "",
         "/// The Hi-Res monsters' animation frames: one WebP sheet per colour, one row of cells per animation.",
         "enum MonsterFrames {", f"    static let cellWidth = {CW}",
         "    static let rows: [(name: String, count: Int, height: Int)] = [" + ", ".join(f'("{k}", {len(v)}, {v[0].height})' for k, v in rows) + "]",
         f"    /// World units covered by one walking cycle, so the feet stay put on the floor.", f"    static let walkCycle = {STRIDE / SW * 44:.2f}", "    static let sheets: [String: String] = ["]
    for tag, f in tiers.items():
        sheet = Image.new("RGBA", (CW * n, H)); y = 0
        for _, v in rows:
            for i, im in enumerate(v): sheet.paste(f(im), (i * CW, y))
            y += v[0].height
        b = io.BytesIO(); sheet.save(b, "WEBP", quality=93, method=6); L.append(f'        "{tag}": "{base64.b64encode(b.getvalue()).decode()}",'); print(tag, sheet.size, len(b.getvalue()) // 1024, "KB")
    b = io.BytesIO(); ICON[0].convert("RGBa").resize((480, 640), Image.LANCZOS).convert("RGBA").save(b, "WEBP", quality=93, method=6)
    L += ["    ]", "    /// The trapped red monster, larger, for the app icon.", f'    static let icon = "{base64.b64encode(b.getvalue()).decode()}"']
    OUT.write_text("\n".join(L + ["}", ""]))

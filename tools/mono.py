"""The second master. `mono` in the engines is an axis between two drawings of the same icon, as in a variable font:
the one in icons/*.omni, and the one computed here, which redraws it the way a monospaced technical typeface would.
Curves become straight runs joined by tight corners, circles become boxes, and every icon fills the same cell.

Each subpath gets `m`, one entry per entry of its `v`:
    vertex    [x, y, r]
    curve     [t, kx, ky, r, x, y] per piece. The curve is split at t; the piece turns into two straight runs
              that meet in a knee k with corner radius r and end in x, y.
Subpaths of straight lines carry no `m`; the engines only tighten their corners.
`e` says how large a serif each open end has room for, from 0 to 1. It belongs to the `serif` axis.
`q` keeps the sides of a shape straight on that axis, because something runs along one of them.
`t` says by how many caps each open end is pulled back, because it stops on another stroke or shares its end.

Where the rules draw something clumsy, `~ part ...` in the .omni file gives the master by hand; see docs/AUTHORING.md.
"""
import math

CELL = (15.6, 18.6)      # what an icon is fitted to, and how far it may be squeezed to get there. Never stretched: parts that touch would part
FIT_X, FIT_Y = (0.86, 1.0), (0.97, 1.0)
LIVE = 9.9               # half of the live area; nothing is stretched past it

sub = lambda a, b: (a[0] - b[0], a[1] - b[1])
add = lambda a, b, k=1: (a[0] + b[0] * k, a[1] + b[1] * k)
cross = lambda a, b: a[0] * b[1] - a[1] * b[0]
dot = lambda a, b: a[0] * b[0] + a[1] * b[1]
mix = lambda a, b, t: (a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t)
def unit(a): l = math.hypot(*a); return (a[0] / l, a[1] / l) if l > 1e-9 else (0.0, 0.0)
def turn(a, b): return math.degrees(math.atan2(cross(a, b), dot(a, b)))
def tight(r): return min(r, .45 + .4 * r)
def axial(d, tol=.03): return min(abs(d[0]), abs(d[1])) < tol


def split(c, t):
    a, b, d, e = c; ab, bd, de = mix(a, b, t), mix(b, d, t), mix(d, e, t); x, y = mix(ab, bd, t), mix(bd, de, t); p = mix(x, y, t)
    return (a, ab, x, p), (p, y, de, e)

def piece(c, t0, t1):
    if t1 < 1: c = split(c, t1)[0]
    return split(c, t0 / t1)[1] if t0 > 0 else c

def at(c, t): return split(c, t)[0][3]
def d0(c): return unit(next((v for v in (sub(c[1], c[0]), sub(c[2], c[0]), sub(c[3], c[0])) if math.hypot(*v) > 1e-4), (0, 0)))
def d1(c): return unit(next((v for v in (sub(c[3], c[2]), sub(c[3], c[1]), sub(c[3], c[0])) if math.hypot(*v) > 1e-4), (0, 0)))

def roots(a, b, c):
    if abs(a) < 1e-9: return [-c / b] if abs(b) > 1e-9 else []
    q = b * b - 4 * a * c
    return [(-b + s * math.sqrt(q)) / (2 * a) for s in (1, -1)] if q >= 0 else []

def breaks(c):
    """Where a curve runs level or upright, and where it changes hands."""
    A = add(add(c[3], c[0], -1), sub(c[1], c[2]), 3); B = add(add(c[0], c[1], -2), c[2]); C = sub(c[1], c[0])
    ts = [t for k in (0, 1) for t in roots(A[k], 2 * B[k], C[k])]
    ts += roots(cross(A, B), cross(A, C), cross(B, C))
    out = []
    for t in sorted(t for t in ts if .04 < t < .96):
        if not out or t - out[-1] > .04: out.append(t)
    return out


def meet(p, u, q, v):
    """Where the line leaving p along u meets the line arriving at q along v, if that lies between them."""
    k = cross(u, v)
    if abs(k) < .05: return None
    w = sub(q, p); s = cross(w, v) / k; t = cross(w, u) / k
    return add(p, u, s) if s > -1e-6 and t < 1e-6 else None


class Path:
    """One subpath: straight vertices, and curves cut into pieces."""
    def __init__(self, s):
        self.v, self.closed = s["v"], bool(s.get("z")); n = len(self.v)
        pt = lambda v: tuple(v[:2]) if len(v) == 3 else tuple(v[4:])
        self.pts = [pt(v) for v in self.v]; self.curves = {}
        for i, v in enumerate(self.v):
            if len(v) == 6: self.curves[i] = [self.pts[i - 1], tuple(v[:2]), tuple(v[2:4]), tuple(v[4:])]
        # A path that ends where it starts, in the same direction, has no ends.
        self.loop = n > 1 and math.dist(self.pts[0], self.pts[-1]) < .02
        self.cuts = {i: breaks(c) + [1.0] for i, c in self.curves.items()}
        self.sweep = sum(abs(turn(d0(q), d1(q))) for i in self.curves for q in self.pieces(i))
        self.pull = {}   # vertex index -> where an attachment moved it
        self.given = s.pop("_m", None)   # drawn by hand
        self.held = {}   # open ends that touch something, and what

    def smooth(self, i):
        """Direction through vertex i if a curve carries on through it, else None."""
        n = len(self.v); j = i + 1
        if i == n - 1:
            if not self.loop: return None
            j = 1
        if i == 0:
            if not self.loop: return None
            i = n - 1
        a = d1(self.curves[i]) if i in self.curves else unit(sub(self.pts[i], self.pts[i - 1]))
        b = d0(self.curves[j]) if j in self.curves else unit(sub(self.pts[j], self.pts[i]))
        return a if abs(turn(a, b)) < 9 else None

    def frees(self, i):
        """Whether curves may straighten up where they arrive at vertex i: at open ends, and at inner corners that stay open."""
        n = len(self.v); a_ = i if i else n - 1; b_ = i + 1 if i < n - 1 else 1
        if self.smooth(i): return False
        if not self.closed: 
            if i in (0, n - 1):
                d = self.level(d0(self.curves[1]) if i == 0 else d1(self.curves[i]), True) if (1 if i == 0 else i) in self.curves else (0, 0); q = self.pts[i]
                # Not when that would run it alongside what it touches, such as an arrowhead.
                return not any(abs(cross(d, unit(sub(b, a)))) < .1 and abs(cross(d, sub(a, q))) < 1.8 for line in self.held.get(i, []) for a, b in zip(line, line[1:]) if math.dist(a, b) > 1)
        elif i in (0, n - 1) and not self.loop: a_, b_ = (0, 1) if i == 0 else (n - 1, 0)
        a = d1(self.curves[a_]) if a_ in self.curves else unit(sub(self.pts[a_], self.pts[a_ - 1]))
        b = d0(self.curves[b_]) if b_ in self.curves else unit(sub(self.pts[b_], self.pts[b_ - 1]))
        line = self.drawn(); area = sum(cross(p, q) for p, q in zip(line, line[1:] + line[:1]))
        return turn(a, b) * area < 0 and self.level((-a[0], -a[1]), True) != self.level(b, True)

    def master(self):
        if self.given:
            out = []
            for i, row in enumerate(self.given):
                if i not in self.curves: out.append(row); continue
                n = len(row) // 5; ts = self.cuts[i] if len(self.cuts[i]) == n else [(k + 1) / n for k in range(n)]
                out.append([v for k in range(n) for v in (ts[k], *row[5 * k:5 * k + 5])])
            return out
        n = len(self.v); P = [self.pull.get(i, p) for i, p in enumerate(self.pts)]; joint = {}
        self.unhook(P)
        # A smooth joint on a slant sits in the middle of a corner: it moves out to where that corner will be.
        for i in range(n):
            if i in self.pull or not (i in self.curves or i + 1 in self.curves): continue
            tan = self.smooth(i)
            if tan is None or axial(tan): continue
            before, after = self.curves.get(i if i else n - 1), self.curves.get(i + 1 if i < n - 1 else 1)
            if not before or not after: continue
            a, b = piece(before, ([0] + self.cuts[i if i else n - 1])[-2], 1), piece(after, 0, self.cuts[i + 1 if i < n - 1 else 1][0])
            if turn(d0(a), d1(a)) * turn(d0(b), d1(b)) <= 0: continue
            k = meet(a[0], d0(a), b[3], d1(b))
            if not k or not (axial(d0(a)) and axial(d1(b))): continue
            r = self.radius(min(math.dist(k, a[0]), math.dist(k, b[3])))
            P[i] = mix(k, self.pts[i], min(1, .42 * r / max(1e-6, math.dist(k, self.pts[i]))))
            joint[i] = r
        out = []
        for i, v in enumerate(self.v):
            if len(v) == 3: out.append([*P[i], tight(v[2])]); continue
            c, t0, row, start = self.curves[i], 0, [], P[i - 1]
            swing = sum(abs(turn(d0(q), d1(q))) for q in self.pieces(i))
            wide = self.closed or self.sweep > 150 or (len(self.v[i - 1]) == 3 and i > 1 and self.smooth(i - 1)) or (i < n - 1 and len(self.v[i + 1]) == 3 and self.smooth(i))
            flat = swing < 34 and not (self.smooth(i) or self.smooth(i - 1))
            for t in self.cuts[i]:
                if flat and i == n - 1 and i not in self.held and not self.closed and abs(P[i][1] - P[i - 1][1]) < .25 * abs(P[i][0] - P[i - 1][0]): P[i] = (P[i][0], P[i - 1][1])
                near_joint = (joint.get(i) if t == 1 else None) or (joint.get(i - 1) if t0 == 0 else None)
                q = piece(c, t0, t); end = P[i] if t == 1 else mix(P[i - 1], P[i], t) if flat else q[3]
                # A corner that stays put keeps its direction even when its end was moved.
                k = None if flat or math.dist(start, end) < .05 or min(abs(start[0] - end[0]), abs(start[1] - end[1])) < .01 else meet(start, self.level(d0(q), wide and t0 == 0 and self.frees(i - 1)), end, self.level(d1(q), wide and t == 1 and self.frees(i)))
                if k is None or abs(turn(d0(q), d1(q))) < 8: k, r = mix(start, end, .5), 0
                else:
                    if self.star(i, q): k = mix(k, mix(start, end, .5), .32)
                    legs = math.dist(start, k), math.dist(k, end)
                    r = near_joint or (self.radius(min(legs)) if min(legs) > .05 else 0)
                row += [t, *k, r, *end]; t0, start = t, end
            out.append(row)
        return out

    def star(self, i, q):
        """Curves that sag between two points, as in a sparkle. A square knee there would eat the middle."""
        line = self.drawn(); area = sum(cross(p, q) for p, q in zip(line, line[1:] + line[:1]))
        return self.closed and len(self.cuts[i]) == 1 and turn(d0(q), d1(q)) * area < 0 and not self.smooth(i) and not self.smooth(i - 1 if i > 1 or not self.loop else len(self.v) - 1)

    def unhook(self, P):
        """An arc that turns a little past upright would end in a hook; its free end runs on straight instead."""
        n = len(self.v)
        if self.closed or self.loop: return
        if n - 1 in self.curves and n - 1 not in self.held and (len(self.cuts[n - 1]) > 1 or n > 2 and self.smooth(n - 2)):
            q = piece(self.curves[n - 1], ([0] + self.cuts[n - 1])[-2], 1); d = d0(q)
            if axial(d) and abs(turn(d, d1(q))) < 40: P[n - 1] = add(q[0], d, dot(sub(q[3], q[0]), d))
        if 1 in self.curves and 0 not in self.held and (len(self.cuts[1]) > 1 or n > 2 and self.smooth(1)):
            q = piece(self.curves[1], 0, self.cuts[1][0]); d = d1(q)
            if axial(d) and abs(turn(d0(q), d)) < 40: P[0] = add(q[3], d, dot(sub(q[0], q[3]), d))

    @staticmethod
    def level(d, end):
        """Where a big curve stops nearly upright or level, its last run is exactly that."""
        if not end or max(abs(d[0]), abs(d[1])) < math.cos(math.radians(38)): return d
        return (math.copysign(1, d[0]), 0) if abs(d[0]) > abs(d[1]) else (0, math.copysign(1, d[1]))

    @staticmethod
    def radius(leg): return min(3.4, .15 + .38 * leg)

    def pieces(self, i):
        t0 = 0
        for t in self.cuts[i]: yield piece(self.curves[i], t0, t); t0 = t

    # Sampled outlines, for finding what rests on what.
    def drawn(self):
        out = [self.pts[0]]
        for i in range(1, len(self.v)):
            out += [at(self.curves[i], k / 16) for k in range(1, 16)] + [self.pts[i]] if i in self.curves else [self.pts[i]]
        return out + ([self.pts[0]] if self.closed else [])

    def curved(self):
        return [[at(c, k / 16) for k in range(17)] for c in self.curves.values()]

    def outline(self):
        """The master as a polyline, corners rounded."""
        rows = self.master(); out = [tuple(rows[0][:2])]
        for e in rows[1:]:
            if len(e) == 3: out.append(tuple(e[:2])); continue
            for k in range(0, len(e), 6):
                _, kx, ky, r, x, y = e[k:k + 6]; a, k_, b = out[-1], (kx, ky), (x, y); u, w = unit(sub(a, k_)), unit(sub(b, k_))
                th = math.acos(max(-1, min(1, dot(u, w)))) if r else 0
                if r and .05 < th < 3.1:
                    t = min(1.15 * r / math.tan(th / 2), math.dist(a, k_), math.dist(b, k_)); p, q = add(k_, u, t), add(k_, w, t)
                    for j in range(7):
                        s = j / 6; out.append(tuple(p[i] * (1 - s) ** 2 + 2 * k_[i] * s * (1 - s) + q[i] * s * s for i in (0, 1)))
                out.append(b)
        return out + ([out[0]] if self.closed else [])


def near(p, line):
    best = (1e9, p)
    for a, b in zip(line, line[1:]):
        d = sub(b, a); l = dot(d, d); t = max(0, min(1, dot(sub(p, a), d) / l)) if l > 1e-12 else 0; q = add(a, d, t); best = min(best, (math.dist(p, q), q))
    return best

def along(p, u, line):
    """Slides p along u until it rests on the line."""
    best = None
    for a, b in zip(line, line[1:]):
        d = sub(b, a); k = cross(u, d)
        if abs(k) < 1e-9: continue
        w = sub(a, p); s, t = cross(w, d) / k, cross(w, u) / k
        if -1e-6 <= t <= 1 + 1e-6 and abs(s) < 3.6 and (best is None or abs(s) < abs(best)): best = s
    return None if best is None else add(p, u, best)


def master(geo):
    """`geo` is every part of one drawing: [(id, subs)]. Fills in the masters."""
    paths = [(pid, s, Path(s)) for pid, g in geo for s in g if "v" in s]
    lines = [(s, p.drawn()) for _, s, p in paths]
    for _, s, p in paths:
        if p.closed or p.loop: continue
        for i in (0, len(p.v) - 1):
            hits = [line for o, line in lines if o is not s and near(p.pts[i], line)[0] < .3]
            if not hits: continue
            p.held[i] = hits
            # Two ends that share a point still need some of each other's caps; an end on the run of a line does not.
            run = any(min(math.dist(p.pts[i], line[0]), math.dist(p.pts[i], line[-1])) > .5 or math.dist(line[0], line[-1]) < .02 for line in hits)
            s.setdefault("t", [0, 0])[1 if i else 0] = .95 if run else .6
    hosts = [(pid, s, p, p.outline(), p.curved()) for pid, s, p in paths if p.curves]
    for pid, s, p in paths:
        n = len(p.v)
        for i in range(n):
            if p.given or i in p.curves and (p.closed or p.loop or i < n - 1): continue
            q = p.pts[i]
            for hid, hs, h, target, curved in hosts:
                if hs is s: continue
                if min(near(q, c)[0] for c in curved) > .36: continue
                if near(q, target)[0] < .05: break
                nb = [p.pts[j] for j in ((i - 1,) if i == n - 1 and not p.closed else (1,) if i == 0 and not p.closed else ()) if len(p.v[max(i, j)]) == 3]
                hit = along(q, unit(sub(q, nb[0])), target) if nb and math.dist(q, nb[0]) > .3 else None
                p.pull[i] = hit or near(q, target)[1]; break
    for pid, s, p in paths:
        if (p.curves or p.pull or p.given or "t" in s) and "m" not in s: s["m"] = p.master()


def bounds(geo):
    xs, ys = [], []
    for _, g in geo:
        for s in g:
            if "dot" in s: x, y, r = s["dot"]; xs += [x - r, x + r]; ys += [y - r, y + r]; continue
            for v, e in zip(s["v"], s.get("m") or s["v"]):
                pts = [e[:2]] if len(v) == 3 else [e[k + j:k + j + 2] for k in range(0, len(e), 6) for j in (1, 4)] if "m" in s else [v[4:]]
                xs += [q[0] for q in pts]; ys += [q[1] for q in pts]
    return min(xs), min(ys), max(xs), max(ys)


def wedges(geo, unseen):
    """How large a serif each open end has room for: `e`, where it is not full size. An end that touches something gets none."""
    subs = [s for _, g in geo for s in g if "v" in s]; there = [pid not in unseen for pid, g in geo for s in g if "v" in s]; lines = [Path({"v": s["v"], "z": s.get("z")}).drawn() for s in subs]
    dots = [s["dot"] for pid, g in geo for s in g if "dot" in s and pid not in unseen]; ends = []
    for s, line in zip(subs, lines):
        if s.get("z") or math.dist(line[0], line[-1]) < .1: continue
        n = sum(math.dist(a, b) for a, b in zip(line, line[1:]))
        for k, run in ((0, line), (1, line[::-1])):
            e = run[0]; far = next((p for p in run if math.dist(p, e) > .05), run[-1]); d = unit(sub(e, far))
            back = next((p for p in run if math.dist(p, e) > 3.2), run[-1]); bent = abs(turn(d, unit(sub(e, back))))
            others = [o for o, seen in zip(lines, there) if o is not line and seen]
            clear = min([near(e, o)[0] for o in others] + [math.dist(e, q[:2]) - q[2] for q in dots] + [9])
            size = 0 if clear < 1.05 else min(1, n / 8.5) * max(.35, 1 - bent / 70)
            ends.append({"s": s, "k": k, "e": e, "d": d, "size": size, "others": others, "clear": clear})
    def corners(q, extra=0): return [add(add(q["e"], q["d"], .7), (-q["d"][1], q["d"][0]), w * (.8 + 1.75 * q["size"])) for w in (1, -1)]
    for _ in range(14):
        tight_ = []
        for q in ends:
            if q["size"] <= 0: continue
            c = corners(q)
            if any(near(p, o)[0] < min(1.35, q["clear"] * .8) for p in c for o in q["others"]) or any(math.dist(p, o[:2]) - o[2] < .6 for p in c for o in dots) \
               or any(math.dist(a, b) < .75 for r in ends if r is not q and r["size"] > 0 for a in c for b in corners(r)): tight_.append(q)
        for q in tight_: q["size"] = q["size"] * .82 if q["size"] > .12 else 0
        if not tight_: break
    for q in ends:
        if q["size"] < .995: q["s"].setdefault("e", [1, 1])[q["k"]] = round(q["size"], 2)


def stiffen(geo):
    """A side that another line runs along must stay straight, or the two would drift apart: `q`."""
    subs = [s for _, g in geo for s in g if "v" in s]
    def sides(s):
        pts = [tuple(v[:2]) if len(v) == 3 else tuple(v[4:]) for v in s["v"]]; ks = range(len(pts)) if s.get("z") else range(1, len(pts))
        return [(pts[k - 1], pts[k]) for k in ks if len(s["v"][k]) == 3 and math.dist(pts[k - 1], pts[k]) > 1.5]
    for s in subs:
        if not s.get("z"): continue
        for a, b in sides(s):
            for o in subs:
                if o is s: continue
                for c, d in sides(o):
                    if abs(cross(unit(sub(b, a)), unit(sub(d, c)))) > .03: continue
                    if sum(near(mix(c, d, t / 8), [a, b])[0] < .3 for t in range(9)) >= 4 or sum(near(mix(a, b, t / 8), [c, d])[0] < .3 for t in range(9)) >= 4: s["q"] = 1


def by_hand(text):
    """`x,y~r` for a vertex, `kx,ky~r>x,y` for a curve, joined by `+` where a curve needs more than one knee."""
    pair = lambda s: [float(n) for n in s.split(",")]
    def one(tok):
        k, _, end = tok.partition(">"); at, _, r = k.partition("~"); return [*pair(at), float(r or 0), *(pair(end) if end else [])]
    return [[n for tok in row.split("+") for n in one(tok)] for row in text.split()]


def cast(ic, rnd):
    n = len(ic.get("states", [])) or 1; boxes = []
    for k in range(n):
        geo = [(p["id"], p["gs"][k] if "gs" in p else p["g"]) for p in ic["parts"]]
        if k and all("gs" not in p for p in ic["parts"]): break
        unseen = {p["id"] for p in ic["parts"] if p.get("hidden")} | {q for t in ic["tracks"] if "v" in t and t["k"] in ("o", "trim", "s", "sx", "sy") and t["v"][k] < .05 for q in t["p"]}
        wedges(geo, unseen); stiffen(geo); master(geo); boxes.append(bounds(geo))
    for p in ic["parts"]:
        if "gs" not in p: continue
        for subs in zip(*p["gs"]):
            if not any("m" in s for s in subs): continue
            for s in subs:
                if "m" not in s: s["m"] = [[*v[:2], tight(v[2])] for v in s["v"]]
            for i in range(len(subs[0]["v"])):
                rows = [s["m"][i] for s in subs]
                want = max(len(r) for r in rows)
                for s, r in zip(subs, rows):
                    while 6 <= len(r) < want: halve(s, i, r)
    x0, y0 = min(b[0] for b in boxes), min(b[1] for b in boxes); x1, y1 = max(b[2] for b in boxes), max(b[3] for b in boxes)
    fit = lambda size, cell, lim, reach: rnd(max(.8, min(max(lim[0], min(lim[1], cell / max(size, 1))), LIVE / max(reach, 1))))
    ic["cell"] = ic.pop("_cell", None) or [fit(x1 - x0, CELL[0], FIT_X, max(12 - x0, x1 - 12)), fit(y1 - y0, CELL[1], FIT_Y, max(12 - y0, y1 - 12))]
    for p in ic["parts"]:
        for g in p.get("gs") or [p["g"]]:
            for s in g:
                if "m" in s: s["m"] = [[rnd(x) for x in r] for r in s["m"]]


def halve(s, i, row):
    """Splits the first piece of a curve on its first straight run, which changes nothing about the drawing."""
    t, kx, ky, r, x, y = row[:6]; a = s["m"][i - 1][-3:-1] if len(s["m"][i - 1]) == 3 else s["m"][i - 1][-2:]
    q = mix(a, (kx, ky), .3)
    row[:0] = [t * .2, *mix(a, q, .5), 0, *q]

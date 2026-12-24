#!/usr/bin/env python3
"""Compile icons/*.omni into the JSON both runtimes read. No dependencies.

    python3 tools/build.py            compile and validate
    python3 tools/build.py --check    validate only, write nothing

The .omni format is documented in docs/AUTHORING.md.
"""
import json, math, re, sys, collections
from pathlib import Path

import mono
import motion
from motion import REST, SHAPES, NEEDS_ORIGIN

ROOT = Path(__file__).resolve().parent.parent
VERSION = "1.5.0"
K = 0.5522847498

# Arrival curves: the ease on a keyframe shapes the segment that ends there.
EASES = {
    "l":  [0, 0, 1, 1],            # linear: a released spin
    "io": [0.65, 0, 0.35, 1],      # already on screen, moves on screen
    "s":  [0.45, 0, 0.55, 1],      # sine: swings, pendulums
    "o":  [0.26, 0.85, 0.4, 1],      # arrival
    "i":  [0.5, 0, 0.84, 0.52],    # departure, gravity
    "b":  [0.34, 1.45, 0.64, 1],   # seats with a small overshoot
    "p":  [0.45, 0, 0.15, 1],      # a pen writing a stroke
    "h":  [],                      # hold, then jump
    "r":  [0.33, 0.66, 0.66, 1],     # rising to an apex, thrown
    "f":  [0.33, 0, 0.66, 0.33],     # falling from one
    "q":  [0.7, 0, 0.2, 1],         # a driven turn
    "c":  [0.2, 0.55, 0.4, 1],      # contact: a hit that gives
}
motion.EASES = EASES
ROLES = {"body", "line", "detail", "dot", "pip", "fill", "glyph", "tint"}
FLAGS = {"accent", "halo", "hidden", "thin", "clip"}
errors, warnings = [], []


def rnd(v):
    v = round(v, 3)
    return int(v) if v == int(v) else v


# ---------------------------------------------------------------- path parser
class PathParser:
    """SVG-like, absolute uppercase / relative lowercase, plus shape shorthands.

    M L H V C Q Z       as in SVG; a point may carry ~r, its design corner radius
    A r large sweep x y circular arc
    G cx cy r a0 a1     arc by clock angle (0 = 12 o'clock, clockwise)
    O cx cy r           circle          E cx cy rx ry    ellipse
    R x y w h r         rounded rect    N cx cy r n rot cr   regular polygon
    S cx cy R r n cr    star            K cx cy R [k]    four-point sparkle
    J cx cy R r n cr    gear outline
    ;                   ends a subpath
    """
    TOKEN = re.compile(r"[A-Za-z;]|~?-?(?:\d+\.?\d*|\.\d+)")

    def __init__(self, text, where):
        self.t = self.TOKEN.findall(text)
        left = self.TOKEN.sub("", text).replace(",", "").strip()
        if left:
            errors.append(f"{where}: unexpected text in path: {left!r}")
        self.i, self.subs, self.cur, self.where = 0, [], None, where
        self.x = self.y = 0.0

    def num(self):
        v = self.t[self.i]; self.i += 1
        return float(v)

    def nums(self, n):
        return [self.num() for _ in range(n)]

    def radius(self, default=0.5):
        if self.i < len(self.t) and self.t[self.i][0] == "~":
            v = float(self.t[self.i][1:]); self.i += 1
            return v
        return default

    def more(self):
        return self.i < len(self.t) and re.match(r"-?[\d.]", self.t[self.i])

    def start(self, x, y, r=0.0):
        self.end()
        self.cur = {"v": [[x, y, r]], "z": False}
        self.x, self.y = x, y

    def end(self):
        if self.cur and len(self.cur["v"]) > 1:
            self.subs.append(self.cur)
        self.cur = None

    def line(self, x, y, r):
        self.cur["v"].append([x, y, r]); self.x, self.y = x, y

    def curve(self, *c):
        self.cur["v"].append(list(c)); self.x, self.y = c[4], c[5]

    def arc(self, cx, cy, r, a0, a1, ry=None):
        ry = r if ry is None else ry
        pt = lambda a: (cx + r * math.sin(a), cy - ry * math.cos(a))
        tg = lambda a: (r * math.cos(a), ry * math.sin(a))
        p = pt(math.radians(a0))
        if self.cur is None:
            self.start(*p)
        elif math.dist(p, (self.x, self.y)) > 1e-3:
            self.line(*p, 0)
        # Cut at the compass points, where the arc runs level or upright: that is where a corner may grow (see mono.py).
        lo, hi = min(a0, a1), max(a0, a1)
        stops = [lo, *(90 * k for k in range(math.ceil(lo / 90), math.floor(hi / 90) + 1) if lo + 4 < 90 * k < hi - 4), hi]
        if a1 < a0: stops.reverse()
        for a, b in zip(stops, stops[1:]):
            a, b = math.radians(a), math.radians(b); h = 4 / 3 * math.tan((b - a) / 4); p, q, u, w = pt(a), pt(b), tg(a), tg(b)
            self.curve(p[0] + h * u[0], p[1] + h * u[1], q[0] - h * w[0], q[1] - h * w[1], *q)

    def svg_arc(self, r, large, sweep, x, y):
        x0, y0 = self.x, self.y; d = math.dist((x0, y0), (x, y)); r = max(r, d / 2 + 1e-9)
        h = math.sqrt(max(r * r - d * d / 4, 0)); sg = 1 if large != sweep else -1
        cx = (x0 + x) / 2 + sg * h * (y0 - y) / d
        cy = (y0 + y) / 2 + sg * h * (x - x0) / d
        ang = lambda px, py: math.degrees(math.atan2(px - cx, cy - py))
        a0, a1 = ang(x0, y0), ang(x, y)
        if sweep and a1 < a0: a1 += 360
        if not sweep and a1 > a0: a1 -= 360
        self.arc(cx, cy, r, a0, a1)
        self.cur["v"][-1][4:] = [x, y]; self.x, self.y = x, y

    def poly(self, pts, r):
        self.end()
        self.cur = {"v": [[x, y, r] for x, y in pts], "z": True}
        self.end()

    def parse(self):
        cmd = None
        while self.i < len(self.t):
            tok = self.t[self.i]
            if tok.isalpha() or tok == ";":
                cmd = tok; self.i += 1
            rel = cmd.islower(); ox, oy = (self.x, self.y) if rel else (0, 0)
            c = cmd.upper()
            if c == ";": self.end(); continue
            if c == "M":
                x, y = self.nums(2); self.start(ox + x, oy + y, self.radius())
                cmd = "l" if rel else "L"
            elif c == "L":
                x, y = self.nums(2); self.line(ox + x, oy + y, self.radius())
            elif c == "H": x = self.num(); self.line(ox + x, self.y, self.radius())
            elif c == "V": y = self.num(); self.line(self.x, oy + y, self.radius())
            elif c == "C":
                n = self.nums(6); self.curve(*[v + (ox if k % 2 == 0 else oy) for k, v in enumerate(n)])
            elif c == "Q":
                n = [v + (ox if k % 2 == 0 else oy) for k, v in enumerate(self.nums(4))]
                x0, y0 = self.x, self.y
                self.curve(x0 + 2/3*(n[0]-x0), y0 + 2/3*(n[1]-y0), n[2] + 2/3*(n[0]-n[2]), n[3] + 2/3*(n[1]-n[3]), n[2], n[3])
            elif c == "A":
                r, lg, sw, x, y = self.nums(5); self.svg_arc(r, int(lg), int(sw), ox + x, oy + y)
            elif c == "Z":
                v = self.cur["v"]
                if len(v[-1]) == 3 and math.dist(v[-1][:2], v[0][:2]) < 1e-3: v[0][2] = v.pop()[2]
                self.cur["z"] = True; self.end()
            elif c == "G": self.arc(*self.nums(5))
            elif c in "OE":
                n = self.nums(3 if c == "O" else 4); self.end()
                self.arc(n[0], n[1], n[2], 0, 360, n[-1]); self.cur["v"][-1][4:] = self.cur["v"][0][:2]
                self.cur["z"] = True; self.end()
            elif c == "R":
                x, y, w, h, r = self.nums(5); self.poly([(x, y), (x + w, y), (x + w, y + h), (x, y + h)], r)
            elif c == "N":
                cx, cy, r, n, rot, cr = self.nums(6)
                self.poly([(cx + r * math.sin(math.radians(rot + 360*k/n)), cy - r * math.cos(math.radians(rot + 360*k/n))) for k in range(int(n))], cr)
            elif c == "S":
                cx, cy, R, r, n, cr = self.nums(6); n = int(n)
                self.poly([(cx + (r if k % 2 else R) * math.sin(math.pi*k/n), cy - (r if k % 2 else R) * math.cos(math.pi*k/n)) for k in range(2*n)], cr)
            elif c == "J":
                cx, cy, R, r, n, cr = self.nums(6); n = int(n); pts = []
                for k in range(n):
                    for rad, off in ((r, -.30), (R, -.17), (R, .17), (r, .30)):
                        a = 2 * math.pi * (k + off) / n
                        pts.append((cx + rad * math.sin(a), cy - rad * math.cos(a)))
                self.poly(pts, cr)
            elif c == "K":
                cx, cy, R = self.nums(3); k = self.num() if self.more() else 0.16
                q = R * k; self.start(cx, cy - R)
                for a, b in (((q, -q), (R, 0)), ((q, q), (0, R)), ((-q, q), (-R, 0)), ((-q, -q), (0, -R))):
                    x0, y0 = self.x - cx, self.y - cy
                    self.curve(cx + x0*.38 + a[0]*.62, cy + y0*.38 + a[1]*.62, cx + b[0]*.38 + a[0]*.62, cy + b[1]*.38 + a[1]*.62, cx + b[0], cy + b[1])
                self.cur["z"] = True; self.end()
            else:
                errors.append(f"{self.where}: unknown command {cmd}"); break
        self.end()
        for s in self.subs:
            s["v"] = [[rnd(n) for n in v] for v in s["v"]]
            if not s["z"]: del s["z"]
            else: s["z"] = 1
        return self.subs


def geometry(text, role, where):
    if role in ("dot", "pip"):
        out = []
        for chunk in text.split(";"):
            m = re.match(r"\s*O\s+(\S+)\s+(\S+)\s+(\S+)\s*$", chunk)
            if not m: errors.append(f"{where}: {role} takes only O x y r"); continue
            out.append({"dot": [rnd(float(v)) for v in m.groups()]})
        return out
    try:
        g = PathParser(text, where).parse()
    except (IndexError, ValueError, TypeError) as e:
        errors.append(f"{where}: bad path ({e})"); return []
    if not g: errors.append(f"{where}: empty path")
    return g


def match_structures(gs, where):
    """Promote lines to curves where a sibling state needs them, so states interpolate vertex for vertex."""
    if len({len(g) for g in gs}) > 1:
        errors.append(f"{where}: states have different subpath counts {[len(g) for g in gs]}"); return
    for subs in zip(*gs):
        if any("dot" in s for s in subs): continue
        if len({len(s["v"]) for s in subs}) > 1:
            errors.append(f"{where}: states have different vertex counts {[len(s['v']) for s in subs]}"); continue
        if len({s.get("z", 0) for s in subs}) > 1: errors.append(f"{where}: open/closed mismatch between states")
        for i in range(1, len(subs[0]["v"])):
            if len({len(s["v"][i]) for s in subs}) > 1:
                for s in subs:
                    a, b = s["v"][i-1][-3:-1] if len(s["v"][i-1]) == 3 else s["v"][i-1][4:], s["v"][i]
                    if len(s["v"][i-1]) == 3: a = s["v"][i-1][:2]
                    if len(b) == 3:
                        s["v"][i] = [rnd(a[0]+(b[0]-a[0])/3), rnd(a[1]+(b[1]-a[1])/3), rnd(a[0]+(b[0]-a[0])*2/3), rnd(a[1]+(b[1]-a[1])*2/3), b[0], b[1]]


# ---------------------------------------------------------------- .omni parser
def parse_file(path):
    icons, cat, ic = [], None, None
    for no, raw in enumerate(path.read_text().splitlines(), 1):
        s = raw.strip(); where = f"{path.name}:{no}"
        if not s or s.startswith("//"): continue
        if s.startswith("#"):
            a, b, g = (x.strip() for x in s[1:].split("|")); cat = {"id": a, "title": b, "group": g}; continue
        if s[0] == "@":
            head, _, tags = s[1:].partition("|"); id_, _, title = head.strip().partition(" ")
            ic = {"id": id_, "title": title.strip(), "cat": cat["id"], "tags": tags.split(), "about": "", "parts": [], "tracks": []}
            ic["_w"] = where; icons.append(ic); continue
        if s[0] == ":": ic["about"] = s[1:].strip(); continue
        if s[0] == "=": ic["states"] = s[1:].split(); continue
        own = s[:2] in ("**", ">>"); first = len(ic["tracks"]) if own else 0   # a gesture of a morph set that leaves its state alone
        if own: s = s[1:]
        if s[0] == "*": ic["_verbs"] = 1; motion.expand(ic, s[1:].strip(), f"{where} {ic['id']}", errors)
        if s[0] == ">": parse_track(ic, s[1:].strip(), f"{where} {ic['id']}")
        if own:
            if "states" not in ic: errors.append(f"{where}: {s[0] * 2} is for icons with states")
            for t in ic["tracks"][first:]: t["g"] = 1
        if s[0] in "*>": continue
        if s[0] == "~":
            pid, _, rows = s[1:].strip().partition(" ")
            if pid == "cell": ic["_cell"] = [float(n) for n in rows.split()]; continue
            pid, _, k = pid.partition("/")
            p = next((p for p in ic["parts"] if p["id"] == pid), None); g = p and (p["gs"][int(k or 0)] if "gs" in p else p["g"])
            try: hand = mono.by_hand(rows)
            except ValueError: hand = []
            if not g or len(g) != 1 or [len(r) == 3 for r in hand] != [len(v) == 3 for v in g[0]["v"]]: errors.append(f"{where} {ic['id']}: ~ {pid} needs one entry for each vertex and curve of a single subpath")
            else: g[0]["_m"] = hand
            continue
        m = re.match(r"(\S+)\s+(\S+)\s+(.*)$", s)
        if not m: errors.append(f"{where}: cannot read {s!r}"); continue
        pid, spec, d = m.groups(); role, *flags = spec.split("+")
        p = {"id": pid, "role": role}
        if role not in ROLES: errors.append(f"{where}: unknown role {role}")
        for f in flags:
            k, _, v = f.partition(":")
            if k not in FLAGS: errors.append(f"{where}: unknown flag {k}")
            p[k] = ([float(n) for n in v.split(",")] if "," in v else v) if k == "clip" else 1
        gs = [geometry(x.strip(), role, f"{where} {ic['id']}.{pid}") for x in d.split("||")]
        if len(gs) == 1: p["g"] = gs[0]
        else: match_structures(gs, f"{where} {ic['id']}.{pid}"); p["gs"] = gs
        ic["parts"].append(p)
    return cat, icons


def parse_track(ic, s, where):
    names, prop, *rest = s.split()
    prop, _, org = prop.partition("@"); fixed = prop.endswith("!"); prop = prop.rstrip("!")
    tr = {"p": names.split(","), "k": prop}
    if org:
        try: tr["at"] = motion.anchor(org, ic, [p for p in ic["parts"] if p["id"] in tr["p"]])
        except ValueError as e: errors.append(f"{where}: {e}"); tr["at"] = [12, 12]
    elif prop in NEEDS_ORIGIN: errors.append(f"{where}: {prop} needs an origin, {prop}@x,y")
    if fixed: tr["fix"] = 1
    if prop not in REST and prop != "d": errors.append(f"{where}: unknown property {prop}")
    if "states" in ic and not (rest and re.match(r"-?[\d.]+:", rest[0])):  # keyframes on a morph set are a flourish
        if prop != "d":
            tr["v"] = [float(n) for n in rest.pop(0).split("|")]
            if len(tr["v"]) != len(ic["states"]): errors.append(f"{where}: needs one value per state")
        win = rest[0] if rest else "0-360:io"
        span, _, e = win.partition(":"); a, b = span.split("-")
        tr["w"] = [float(a), float(b), e or "io"]; eases = [e or "io"]
    else:
        keys = []
        for k in rest:
            b = k.split(":"); keys.append([float(b[0]), float(b[1]), b[2] if len(b) > 2 else "io"])
        tr["t"] = keys; eases = [k[2] for k in keys]
        if [k[0] for k in keys] != sorted(k[0] for k in keys): errors.append(f"{where}: keyframes out of order")
    for e in eases:
        if e not in EASES: errors.append(f"{where}: unknown ease {e}")
    ic["tracks"].append(tr)


def trim_to_bodies(ic):
    """Marks details that end on a body's straight edge. When corners are rounder than drawn that edge curves
    inwards, so the engines trim these details to the body instead of letting them poke out."""
    def on_edge(p, sub):
        v = sub.get("v", [])
        for i in range(len(v)):
            a, b = v[i - 1], v[i]
            if len(b) != 3 or (i == 0 and not sub.get("z")): continue
            a = a[:2] if len(a) == 3 else a[4:]
            d = math.dist(a, b[:2])
            if d > 1 and abs(math.dist(a, p) + math.dist(p, b[:2]) - d) < 0.004: return True
        return False
    for i, p in enumerate(ic["parts"]):
        if p["role"] != "detail" or "clip" in p: continue
        ends = [q[:2] if len(q) == 3 else q[4:] for s in (p.get("g") or p["gs"][0]) if not s.get("z") for q in (s["v"][0], s["v"][-1])]
        for b in ic["parts"][:i]:
            if b["role"] == "body" and any(on_edge(e, s) for e in ends for s in (b.get("g") or b["gs"][0])): p["in"] = b["id"]


def sharpen_joints(ic):
    """Where a stroke ends on another part's corner (an arrow shaft in its head), that corner stays sharp.
    Rounding would pull it back and leave the end of the stroke sticking out as a nub."""
    n = len(ic.get("states", [])) or 1
    for k in range(n):
        geo = [(p, p["gs"][k] if "gs" in p else p.get("g", [])) for p in ic["parts"]]
        ends = [(p["id"], q[:2] if len(q) == 3 else q[4:]) for p, g in geo if p["role"] in ("line", "detail") for s in g if "v" in s and not s.get("z") for q in (s["v"][0], s["v"][-1])]
        for p, g in geo:
            for s in g:
                if s.get("z"): continue  # a line that ends on a closed shape is covered by its outline
                for v in s.get("v", []):
                    if len(v) == 3 and v[2] and any(o != p["id"] and math.dist(e, v[:2]) < 0.4 for o, e in ends): v[2] = 0


# ---------------------------------------------------------------- validation
def validate(ic):
    w = f"{ic['_w']} {ic['id']}"; parts = {p["id"]: p for p in ic["parts"]}
    if len(parts) != len(ic["parts"]): errors.append(f"{w}: duplicate part id")
    if not ic["about"]: errors.append(f"{w}: no motion sentence")
    if not any("accent" in p for p in ic["parts"]): errors.append(f"{w}: no accent part")
    n = len(ic.get("states", []))
    for p in ic["parts"]:
        if "gs" in p and len(p["gs"]) != n: errors.append(f"{w}.{p['id']}: {len(p['gs'])} poses for {n} states")
        c = p.get("clip")
        if isinstance(c, str) and c not in parts: errors.append(f"{w}: clip to unknown part {c}")
        if not p.get("hidden"):
            for g in p.get("gs", [p.get("g", [])]):
                for s in g:
                    pts = [s["dot"][:2]] if "dot" in s else [v[-3:-1] if len(v) == 3 else v[4:] for v in s["v"]]
                    pts = [s["dot"][:2]] if "dot" in s else [v[:2] if len(v) == 3 else v[4:] for v in s["v"]]
                    for x, y in pts:
                        if not (1.4 <= x <= 22.6 and 1.4 <= y <= 22.6) and not c: errors.append(f"{w}.{p['id']}: ({x},{y}) leaves the live area")
    if not ic["tracks"]: errors.append(f"{w}: no motion")
    # A part drawn, faded or grown from nothing is invisible at 0 ms, so its other tracks may start anywhere.
    enters = {p for t in ic["tracks"] if "t" in t and t["k"] in ("o", "trim", "s", "sx", "sy") and t["t"][0][1] == 0 for p in t["p"]}
    for t in ic["tracks"]:
        for p in t["p"]:
            if p not in parts: errors.append(f"{w}: track on unknown part {p}"); continue
            if t["k"] in ("trim", "trim0") and len(parts[p].get("g") or parts[p]["gs"][0]) > 1:
                errors.append(f"{w}: {p} is trimmed but has several subpaths; split it")
            if "t" in t:
                rest = 0 if t["k"] == "o" and parts[p].get("hidden") else REST[t["k"]]
                for end in (t["t"][0], t["t"][-1]):
                    v = end[1]
                    ok = abs(v - rest) < 1e-6 or (t["k"] == "rot" and t.get("fix"))
                    # A part that starts hidden may enter from anywhere, but every part must land on rest.
                    if not ok and end is t["t"][-1] and not parts[p].get("hidden"): errors.append(f"{w}: {p}.{t['k']} ends at {v}, rest is {rest}")
                    if not ok and end is t["t"][0] and not parts[p].get("hidden") and p not in enters: errors.append(f"{w}: {p}.{t['k']} starts at {v}, rest is {rest}")
    ic["dur"] = max(t["w"][1] if "w" in t else t["t"][-1][0] for t in ic["tracks"] if "g" not in t)
    if own := [t for t in ic["tracks"] if "g" in t]:
        ic["solo"] = max(t["t"][-1][0] for t in own)
        if any("gs" in p for p in parts.values()) or any("v" in t and (t["k"] != "rot" or any(v % 90 for v in t["v"])) for t in ic["tracks"]) or any(t["k"] in ("kx", "ky", "bx", "by") for t in own):
            errors.append(f"{w}: >> and ** need states that differ by quarter turns, and no skews or bends")
    once = collections.Counter((p, t["k"]) for t in ic["tracks"] for p in t["p"] if t["k"] not in SHAPES)
    errors.extend(f"{w}: {p} has {n} {k} tracks, and only the last would show" for (p, k), n in once.items() if n > 1)
    if "states" in ic and any(t["k"] in ("bx", "by") and "w" in t for t in ic["tracks"]): errors.append(f"{w}: a bend cannot differ between states")
    if ic["dur"] > 2000: warnings.append(f"{w}: {ic['dur']}ms is long")
    for t in ic["tracks"]:
        for k in t.get("t", []): k[0] = rnd(k[0]); k[1] = rnd(k[1])
        for f in ("at", "w", "v"):
            if f in t: t[f] = [rnd(v) if isinstance(v, float) else v for v in t[f]]
    ic["dur"] = rnd(ic["dur"]); del ic["_w"]
    for t in ic["tracks"]: t.pop("verb", None)


def main():
    cats, icons = [], []
    for f in sorted((ROOT / "icons").glob("*.omni")):
        c, i = parse_file(f); cats.append(c); icons += i
    for ic in icons: trim_to_bodies(ic); sharpen_joints(ic); motion.order(ic); motion.centre_spins(ic); motion.lead_out(ic); validate(ic)
    if not errors:
        for ic in icons: mono.cast(ic, rnd)
    seen = collections.Counter()
    for ic in icons:
        for n in [ic["id"]] + ic.get("states", []): seen[n] += 1
    errors.extend(f"name used twice: {n}" for n, c in seen.items() if c > 1)
    # Swap test, mechanised: identical choreography on two icons means at least one is decoration.
    sig = collections.defaultdict(list)
    for ic in icons:
        if "states" not in ic and not ic.get("_verbs"): sig[json.dumps([[t["k"], t["t"]] for t in ic["tracks"]])].append(ic["id"])
    warnings.extend(f"same motion on {', '.join(v)}" for v in sig.values() if len(v) > 1)
    for x in warnings: print("warn ", x)
    for x in errors: print("ERROR", x)
    glyphs = sum(len(i.get("states", [1])) for i in icons)
    print(f"{len(icons)} icons, {glyphs} glyphs, {sum('states' in i for i in icons)} morph sets, {len(cats)} categories, {len(errors)} errors")
    if errors: return 1
    for ic in icons: ic.pop("_verbs", None)
    if "--check" in sys.argv: return 0
    data = json.dumps({"version": VERSION, "grid": 24, "eases": EASES, "categories": cats, "icons": icons}, separators=(",", ":"), ensure_ascii=False)
    (ROOT / "Sources/OmniIcons/Resources/omni-icons.json").write_text(data)
    (ROOT / "web/icons.js").write_text("// Generated by tools/build.py. Edit icons/*.omni instead.\nexport default " + data + ";\n")
    names = [(i["id"], i["title"]) for i in icons]
    states = [(s, f"{i['title']}: {s}") for i in icons for s in i.get("states", [])]
    camel = lambda s: (lambda p: p[0] + "".join(w.capitalize() for w in p[1:]))(s.split("-"))
    kw = {"repeat", "import", "switch", "case", "default", "return", "in", "is", "as", "self", "init", "public", "extension", "func", "protocol", "subscript", "operator", "where", "while", "for", "if", "else", "do", "try", "catch", "throw", "class", "struct", "enum", "let", "var", "static", "break", "continue", "guard", "defer", "true", "false", "nil", "super", "any", "some"}
    sw = lambda s: (f"`{camel(s)}`" if camel(s) in kw else ("_" + camel(s) if camel(s)[0].isdigit() else camel(s)))
    lines = [f"    /// {t}\n    static let {sw(n)} = OmniIconName(\"{n}\")" for n, t in names + states]
    (ROOT / "Sources/OmniIcons/OmniIconName+Generated.swift").write_text("// Generated by tools/build.py. Edit icons/*.omni instead.\n\npublic extension OmniIconName {\n" + "\n".join(lines) + "\n}\n")
    union = "\n".join(f'  | "{n}"' for n, _ in names + states)
    (ROOT / "web/names.d.ts").write_text("// Generated by tools/build.py. Edit icons/*.omni instead.\nexport type OmniIconName =\n" + union + ";\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())

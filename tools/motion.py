"""Motion verbs. `* parts verb args @anchor +delay xpace` becomes ordinary keyframe tracks at build time.

A verb carries what an animator would add by hand: a wind-up before the move, stretch at speed, squash on impact,
overlap between parts, and a decay that ends exactly on rest. docs/AUTHORING.md lists them.
"""
import math, re

REST = {"x": 0, "y": 0, "rot": 0, "kx": 0, "ky": 0, "bx": 0, "by": 0, "s": 1, "sx": 1, "sy": 1, "o": 1, "trim": 1, "trim0": 0, "fill": 0, "w": 1}
SHAPES = ("x", "y", "rot", "kx", "ky", "bx", "by", "s", "sx", "sy")
NEEDS_ORIGIN = ("rot", "kx", "ky", "bx", "by", "s", "sx", "sy")
LEAD = 130  # ms a visible part takes to leave before it enters again


# ---------------------------------------------------------------- where things are
def box(parts):
    xs, ys = [], []
    for p in parts:
        for s in p.get("g") or p["gs"][0]:
            if "dot" in s: x, y, r = s["dot"]; xs += [x - r, x + r]; ys += [y - r, y + r]; continue
            pen = None
            for v in s["v"]:
                if len(v) == 3: pts = [v[:2]]
                else:
                    a, b, c, d = pen, v[0:2], v[2:4], v[4:6]
                    pts = [[(1-t)**3*a[i] + 3*(1-t)**2*t*b[i] + 3*(1-t)*t*t*c[i] + t**3*d[i] for i in (0, 1)] for t in (.25, .5, .75, 1)]
                xs += [q[0] for q in pts]; ys += [q[1] for q in pts]; pen = pts[-1]
    return min(xs), min(ys), max(xs), max(ys)


def anchor(name, ic, parts):
    """@c center, @t @b @l @r edges, @tl… corners; `@b:part` measures another part; `@x,y` is a point."""
    if "," in name: return [float(n) for n in name.split(",")]
    side, _, of = name.partition(":")
    if of: parts = [p for p in ic["parts"] if p["id"] in of.split("+")]
    if not parts or not re.fullmatch(r"c|[tb]?[lr]?", side) or not side: raise ValueError(f"unknown anchor @{name}")
    x0, y0, x1, y1 = box(parts)
    return [x0 if "l" in side else x1 if "r" in side else (x0 + x1) / 2, y0 if "t" in side else y1 if "b" in side else (y0 + y1) / 2]


# ---------------------------------------------------------------- a gap that runs along a line
def ease(c, x):
    if x >= 1: return 1
    if x <= 0 or not c: return 0
    f = lambda a, b, t: ((1 - 3*b + 3*a) * t + 3*b - 6*a) * t * t + 3*a*t
    lo, hi = 0, 1
    for _ in range(30):
        t = (lo + hi) / 2
        if f(c[0], c[2], t) < x: lo = t
        else: hi = t
    return f(c[1], c[3], t)


def value(keys, ms):
    if ms <= keys[0][0]: return keys[0][1]
    for a, b in zip(keys, keys[1:]):
        if ms < b[0]: return a[1] + (b[1] - a[1]) * ease(EASES[b[2]], (ms - a[0]) / (b[0] - a[0]))
    return keys[-1][1]


EASES = {}  # filled in by build.py


def eraser(pen, start, lead=110):
    """Keys for an eraser that runs just ahead of the pen, so a line is rewritten without ever being gone. None if the pen is too fast."""
    done = next(k[0] for k in pen if k[1] >= 1); moves = [b for a, b in zip(pen, pen[1:]) if b[1] != a[1]]
    e = moves[0][2] if len(moves) == 1 and moves[0][2] in ("p", "io", "s", "o", "l") else "io"
    for early in (55, 75, 95, 120, 150):
        begin, end = start - min(early, lead), done - min(early, (done - start) * .4)
        keys = [[0, 0, "l"], [max(0, begin), 0, "l"], [end, 1, e], [done - 13, 1, "l"], [done - 12, 0, "h"]]  # once the pen has caught up, the eraser is put away
        if begin >= 0 and end < done - 14 and all(value(keys, ms) - value(pen, ms) > .008 for ms in range(int(start), int(end), 6)):
            return begin, [k for i, k in enumerate(keys) if i != 1 or begin > 0]
    return None


# ---------------------------------------------------------------- verbs
# Each returns (property, keys[, "!"]). Keys are [ms, value, ease of the segment that ends here].
def decay(prop, a, times, ratio=.62, rest=0, first="s"):
    keys, v = [[0, rest, "l"]], a
    for i, t in enumerate(times):
        keys.append([t, rest + (0 if i == len(times) - 1 else v), first if i == 0 else "s"]); v *= -ratio
    return prop, keys


def swing(a=12, beats=5, prop="rot"):
    """Pushed once, then swings on its hinge until it is still."""
    return [decay(prop, a, [150] + [150 + 195 * i for i in range(1, int(beats))])]


def lean(a=8, _=0):
    """Winds back, leans with its base planted, rocks upright. Positive leans right."""
    a = -a
    return [("kx", [[0, 0, "l"], [110, -a * .3, "io"], [320, a, "io"], [520, -a * .4, "s"], [690, a * .16, "s"], [840, 0, "s"]])]


def whip(a=2, beats=5): return [decay("bx", a, [150] + [150 + 185 * i for i in range(1, int(beats))], .6)]
def flap(a=2, beats=5): return [decay("by", a, [150] + [150 + 185 * i for i in range(1, int(beats))], .6)]


def rattle(a=.8, beats=7):
    return [decay("x", a, [45 + 62 * i for i in range(int(beats))], .8)]


def hop(h=3, _=0, tall=12):
    """Crouches, jumps, hangs, lands, squashes, settles. Anchor it to the ground."""
    k = min(1, h / 3) * .5 + .5; q = lambda v: 1 + (v - 1) * k * max(.45, min(1, 11 / tall))
    return [("y", [[0, 0, "l"], [120, 0, "l"], [310, -h, "r"], [490, 0, "f"], [600, 0, "l"], [660, -h * .12, "r"], [720, 0, "f"]]),
            ("sy", [[0, 1, "l"], [105, q(.86), "io"], [190, q(1.08), "o"], [310, 1, "s"], [480, q(1.07), "s"], [575, q(.85), "c"], [690, q(1.05), "s"], [820, 1, "s"]]),
            ("sx", [[0, 1, "l"], [105, q(1.1), "io"], [190, q(.94), "o"], [310, 1, "s"], [480, q(.95), "s"], [575, q(1.12), "c"], [690, q(.96), "s"], [820, 1, "s"]])]


def pop(a=.14, _=0):
    """Dips, bursts past full size, and wobbles like jelly."""
    return [("s", [[0, 1, "l"], [95, 1 - a * .55, "io"], [250, 1 + a, "o"], [450, 1, "s"]]),
            ("sx", [[0, 1, "l"], [200, 1, "l"], [310, 1 + a * .4, "s"], [430, 1 - a * .3, "s"], [550, 1 + a * .14, "s"], [670, 1, "s"]]),
            ("sy", [[0, 1, "l"], [200, 1, "l"], [310, 1 - a * .4, "s"], [430, 1 + a * .3, "s"], [550, 1 - a * .14, "s"], [670, 1, "s"]])]


def thud(a=.12, _=0, tall=12):
    """Takes a hit: squashes against the anchor and recovers."""
    a *= max(.6, min(1, 13 / tall))
    return [("sy", [[0, 1, "l"], [85, 1 - a, "c"], [190, 1 + a * .4, "s"], [310, 1 - a * .15, "s"], [430, 1, "s"]]),
            ("sx", [[0, 1, "l"], [85, 1 + a * .75, "c"], [190, 1 - a * .3, "s"], [310, 1 + a * .1, "s"], [430, 1, "s"]])]


def stretch(dx, dy, keys):
    if abs(dx) > 4 * abs(dy): a, b = "sx", "sy"
    elif abs(dy) > 4 * abs(dx): a, b = "sy", "sx"
    else: return []
    n = min(1, math.hypot(dx, dy) / 3)
    return [(a, [[t, 1 + v * n, e] for t, v, e in keys]), (b, [[t, 1 - v * n * .55, e] for t, v, e in keys])]


def nudge(dx, dy=0):
    """Winds up, goes there, holds a breath, comes back past rest and settles."""
    f = [[0, 0, "l"], [110, -.2, "io"], [310, 1.06, "io"], [390, 1, "s"], [450, 1, "l"], [640, -.12, "io"], [780, 0, "s"]]
    return [(p, [[t, v * d, e] for t, v, e in f]) for p, d in (("x", dx), ("y", dy)) if d] + \
        stretch(dx, dy, [[0, 0, "l"], [110, -.07, "io"], [210, .1, "s"], [330, -.04, "s"], [440, 0, "s"], [540, .06, "s"], [650, -.03, "s"], [780, 0, "s"]])


def fly(dx, dy=0):
    """Winds up, leaves along its own direction, and arrives again from behind."""
    f = [[0, 0, "l"], [130, -.14, "io"], [330, 1, "i"], [331, -1, "h"], [590, .07, "o"], [740, 0, "s"]]
    return [(p, [[t, v * d, e] for t, v, e in f]) for p, d in (("x", dx), ("y", dy)) if d] + \
        [("o", [[0, 1, "l"], [240, 1, "l"], [325, 0, "l"], [340, 0, "l"], [430, 1, "l"]])] + \
        stretch(dx, dy, [[0, 0, "l"], [130, -.12, "io"], [300, .16, "i"], [331, .12, "l"], [560, -.07, "s"], [660, .03, "s"], [740, 0, "s"]])


def press(dy=1.2, dx=0):
    """Pushed in, then springs back up past rest."""
    return [(p, [[0, 0, "l"], [100, d, "o"], [170, d, "l"], [320, -d * .32, "s"], [440, d * .1, "s"], [540, 0, "s"]]) for p, d in (("x", dx), ("y", dy)) if d]


def draw(lead=120, pen=430):
    """The line is written again: an eraser runs ahead of the pen."""
    begin, rub = eraser([[0, 0, "l"], [lead, 0, "l"], [lead + pen, 1, "p"]], lead, lead)
    return [("trim0", rub), ("trim", [[0, 1, "l"], [begin, 1, "l"], [begin + 1, 0, "h"], [lead, 0, "l"], [lead + pen, 1, "p"]])]


def spin(turn=360, _=0):
    """Winds back, turns, runs a little past and drops into place. For shapes that look the same after the turn."""
    w = math.copysign(min(16, abs(turn) * .1), turn)
    return [("rot", [[0, 0, "l"], [130, -w, "io"], [640, turn + w * .6, "q"], [780, turn - w * .15, "s"], [880, turn, "s"]], "!")]


def tilt(a=14, _=0):
    """Winds back, tips over, holds, and rocks home."""
    return [("rot", [[0, 0, "l"], [110, -a * .22, "io"], [310, a * 1.08, "io"], [390, a, "s"], [470, a, "l"], [680, -a * .24, "io"], [820, a * .08, "s"], [940, 0, "s"]])]


def swingopen(a=25, _=0):
    """A lid: resists, opens on its hinge, hangs, falls shut and bounces."""
    return [("rot", [[0, 0, "l"], [90, -a * .05, "io"], [310, a, "o"], [430, a * .94, "s"], [620, 0, "f"], [700, a * .16, "r"], [780, 0, "f"]])]


def blink(low=.1, _=0): return [("sy", [[0, 1, "l"], [80, low, "i"], [120, low, "l"], [250, 1, "o"]])]


def blink2(low=.1, _=0):
    return [("sy", [[0, 1, "l"], [80, low, "i"], [110, low, "l"], [220, 1, "o"], [330, 1, "l"], [400, low, "i"], [430, low, "l"], [560, 1, "o"]])]


def pulse(a=.12, dim=.3):
    """Passes a signal on: swells from the anchor and dims for a moment. Stagger it outward from the source."""
    return [("s", [[0, 1, "l"], [120, 1 + a, "o"], [380, 1, "s"]]), ("o", [[0, 1, "l"], [90, dim, "l"], [330, 1, "l"]])]


def glow(dim=.25, _=0): return [("o", [[0, 1, "l"], [90, dim, "l"], [320, 1, "s"]])]


def emit(a=.5, _=0):
    """For hidden parts: thrown out from the anchor, then gone."""
    return [("s", [[0, a, "l"], [420, 1.12, "o"]]), ("o", [[0, 0, "l"], [50, 1, "l"], [240, 1, "l"], [420, 0, "l"]])]


def beat(a=.14, _=0):
    """Lub-dub."""
    return [("s", [[0, 1, "l"], [90, 1 - a * .4, "io"], [200, 1 + a, "o"], [310, 1 - a * .15, "s"], [420, 1 + a * .7, "o"], [560, 1 - a * .1, "s"], [700, 1, "s"]])]


def refill(low=.2, _=0, prop="sx"):
    """Drains, then fills with a slosh. Anchor it to the end that stays."""
    return [(prop, [[0, 1, "l"], [210, low, "io"], [280, low, "l"], [620, 1.05, "o"], [740, .985, "s"], [840, 1, "s"]])]


def breathe(a=.06, _=0): return [("s", [[0, 1, "l"], [320, 1 + a, "s"], [720, 1 - a * .3, "s"], [900, 1, "s"]])]


def bob(h=1.4, beats=5): return [decay("y", -h, [170] + [170 + 200 * i for i in range(1, int(beats))], .55)]


def roll(a=20, r=0):
    """Rolls along the ground and back. The second number is the wheel's radius, and sets how far it travels."""
    d = math.radians(a) * r
    f = [[0, 0, "l"], [110, -.15, "io"], [400, 1.04, "io"], [500, .96, "s"], [560, 1, "s"], [800, -.12, "io"], [950, 0, "s"]]
    return ([("x", [[t, v * d, e] for t, v, e in f])] if r else []) + [("rot", [[t, v * a, e] for t, v, e in f])]


VERBS = {
    "swing": swing, "swingx": lambda a=2, b=5: swing(a, b, "x"), "swingy": lambda a=2, b=5: swing(a, b, "y"), "lean": lean, "whip": whip, "flap": flap,
    "rattle": rattle, "hop": hop, "pop": pop, "thud": thud, "nudge": nudge, "fly": fly, "press": press, "draw": draw, "spin": spin, "tilt": tilt,
    "open": swingopen, "blink": blink, "blink2": blink2, "pulse": pulse, "glow": glow, "emit": emit, "beat": beat, "refillx": refill,
    "refilly": lambda a=.2, b=0: refill(a, b, "sy"), "breathe": breathe, "bob": bob, "roll": roll,
}


def height(parts): b = box(parts); return max(1, b[3] - b[1])


def expand(ic, text, where, errors):
    """One `*` line. `verb:60` starts each listed part 60 ms after the one before."""
    try:
        names, verb, *rest = text.split()
        verb, _, gap = verb.partition(":"); names = names.split(",")
        nums, at, delay, pace, leader = [], None, 0.0, 1.0, None
        for r in rest:
            if r[0] == "@": at = r[1:]
            elif r[0] == "+": delay = float(r[1:])
            elif r[0] == "x": pace = float(r[1:])
            elif re.fullmatch(r"-?[\d.]+(,-?[\d.]+)?", r): nums += [float(n) for n in r.split(",")]
            else: leader = r
        parts = [next(p for p in ic["parts"] if p["id"] == n) for n in names]
        out = []
        for i, group in enumerate([[p] for p in parts] if gap else [parts]):
            wait = delay + i * float(gap or 0)
            if verb == "follow":  # the leader's motion, a little late and a little larger or smaller
                lag, gain = (nums + [55, 1][len(nums):])[:2]
                made = [(t["k"], [[ms + lag, REST[t["k"]] + (v - REST[t["k"]]) * gain, e] for ms, v, e in t["t"]], "!" if t.get("fix") else "", t.get("at"))
                        for t in ic["tracks"] if leader in t["p"] and t["k"] in SHAPES]
                if not made: raise ValueError(f"{leader} has no motion to follow")
            else:
                made = [(m[0], [[ms * pace, v, e] for ms, v, e in m[1]], m[2] if len(m) > 2 else "", None) for m in (VERBS[verb](*(nums + [0, 0])[:max(len(nums), 2)] if nums else VERBS[verb].__defaults__[:2], tall=height(group)) if verb in ("hop", "thud") else VERBS[verb](*nums))]
            for k, keys, fix, org in made:
                if wait or keys[0][0] > 0: keys = [[0, keys[0][1], "l"]] + [[ms + wait, v, "l" if j == 0 else e] for j, (ms, v, e) in enumerate(keys)]
                t = {"p": [p["id"] for p in group], "k": k, "t": keys, "verb": verb}
                if k in NEEDS_ORIGIN: t["at"] = org or anchor(at or "c", ic, group)
                if fix: t["fix"] = 1
                out.append(t)
        ic["tracks"] += out
    except (StopIteration, KeyError, ValueError, TypeError, IndexError) as e:
        errors.append(f"{where}: cannot read verb {text!r} ({type(e).__name__} {e})")


def order(ic):
    """Full turns happen in an object's own frame: a ball spins inside its squash and its flight, not the other way round."""
    ic["tracks"].sort(key=lambda t: t["k"] == "rot" and bool(t.get("fix")))


def centre_spins(ic):
    """A shape that turns onto itself must turn about its exact center, or it lands a hair off. Snaps an origin that was rounded by hand."""
    for t in ic["tracks"]:
        if t["k"] != "rot" or not t.get("fix") or "t" not in t or t["t"][-1][1] % 360 == 0: continue
        a = math.radians(t["t"][-1][1]); parts = [p for p in ic["parts"] if p["id"] in t["p"]]
        pts = [q for p in parts for s in (p.get("g") or p["gs"][0]) for q in ([s["dot"][:2]] if "dot" in s else [v[:2] if len(v) == 3 else v[4:] for v in s["v"]])]
        def off(c):
            turned = [(c[0] + (x-c[0])*math.cos(a) - (y-c[1])*math.sin(a), c[1] + (x-c[0])*math.sin(a) + (y-c[1])*math.cos(a)) for x, y in pts]
            return max(min(math.dist(q, r) for r in pts) for q in turned)
        uniq = sorted({(round(x, 2), round(y, 2)) for x, y in pts}); b = box(parts)
        near = [c for c in ([sum(q[0] for q in uniq) / len(uniq), sum(q[1] for q in uniq) / len(uniq)], [(b[0] + b[2]) / 2, (b[1] + b[3]) / 2]) if math.dist(c, t["at"]) < .4]
        best = min(near, key=off, default=None)
        if best and off(best) < .02 < off(t["at"]) + .015: t["at"] = [round(v, 3) for v in best]


# ---------------------------------------------------------------- leaving before entering
def lead_out(ic):
    """A part that is on screen and is about to be drawn, faded or grown in must first leave, or it blinks away in one frame.
    Lines run off their own end; shapes shrink or fade. The exit is placed right before the entrance, so the icon stays readable."""
    if "states" in ic: return
    hidden = {p["id"] for p in ic["parts"] if p.get("hidden")}; tracks = ic["tracks"]
    def away(t):
        v, r = t["t"][0][1], REST[t["k"]]
        return not (abs(v - r) < 1e-6 or (t["k"] == "rot" and t.get("fix") and abs(v % 360) < 1e-6))
    late = [t for t in tracks if away(t) and not set(t["p"]) <= hidden]
    if not late: return
    groups = []
    for t in late:
        touching = [g for g in groups if any(set(t["p"]) & set(q["p"]) for q in g)]
        groups = [g for g in groups if g not in touching] + [[t] + [q for g in touching for q in g]]
    def begins(t):
        i = 0
        while i + 1 < len(t["t"]) and t["t"][i + 1][1] == t["t"][0][1]: i += 1
        return t["t"][i][0]
    starts = [min(begins(t) for t in g) for g in groups]
    shift = max(0, LEAD - min(starts))
    if shift:
        for t in tracks: t["t"] = [[0, t["t"][0][1], "l"]] + [[ms + shift, v, e if i else "l"] for i, (ms, v, e) in enumerate(t["t"])]
    extra = []
    for g, start in zip(groups, starts):
        end = start + shift; begin = end - LEAD
        concealed = {p for t in g if t["k"] in ("o", "trim", "s", "sx", "sy") and t["t"][0][1] == 0 for p in t["p"]}
        wiped = {p for t in tracks if t["k"] == "trim0" for p in t["p"]}
        for t in g:
            v0, r = t["t"][0][1], REST[t["k"]]; n = next((i for i, k in enumerate(t["t"]) if k[1] != t["t"][0][1]), len(t["t"]))
            after = [[max(k[0], end + 2), k[1], k[2]] if i == n else k for i, k in enumerate(t["t"]) if i >= n or k[0] > end + 1]
            gone = set(t["p"]) <= concealed
            if t["k"] == "trim" and v0 == 0 and not set(t["p"]) & wiped:
                rub = eraser([[0, 0, "l"], [end, 0, "l"]] + after, end) if any(k[1] >= 1 for k in after) else None
                if rub:
                    extra.append({"p": t["p"], "k": "trim0", "t": rub[1]})
                    t["t"] = [[0, 1, "l"], [rub[0], 1, "l"], [rub[0] + 1, 0, "h"], [end, 0, "l"]] + after
                else:
                    extra.append({"p": t["p"], "k": "trim0", "t": [[0, 0, "l"], [begin, 0, "l"], [end, 1, "i"], [end + 1, 0, "h"]]})
                    t["t"] = [[0, 1, "l"], [end, 1, "l"], [end + 1, 0, "h"]] + after
            elif v0 == 0 and t["k"] in ("o", "trim", "s", "sx", "sy"): t["t"] = [[0, r, "l"], [begin, r, "l"], [end, 0, "l" if t["k"] == "o" else "i"]] + after
            elif gone: t["t"] = [[0, r, "l"], [end, r, "l"], [end + 1, v0, "h"]] + after
            else: t["t"] = [[0, r, "l"], [begin, r, "l"], [end, v0, "io"]] + after
            if t["t"][1][0] == 0: t["t"].pop(0)
    ic["tracks"] += extra

// Omni Icons engine. Pure functions: icon + config + pose -> paint operations -> SVG.
// Sources/OmniIcons/Engine.swift is the same algorithm; Tests/ParityTests.swift holds them together.

export const defaults = Object.freeze({
  variant: "outline",     // outline | duotone | solid
  size: 24,
  stroke: 1.5,            // on the 24 grid
  detail: 1,              // weight of secondary strokes, as a fraction of stroke
  roundness: 1,           // 0 sharp, 1 as designed, 2 softest
  smoothing: 0.6,         // 0 circular corners, 1 continuous corners
  balance: 0,             // corner symmetry: 0 even, +1 / -1 leaf shapes on either diagonal
  mono: 0,                // 0 as drawn, 1 redrawn like a monospaced technical typeface
  serif: 0,               // 0 as drawn, 1 as if written with a broad nib: thick and thin, flared ends, pointed corners
  cut: 0,                 // 0 corners are round, 1 corners are cut off straight
  cap: "auto",            // auto | round | square | butt
  gap: 1.25,              // clearance cut around overlapping parts
  color: "currentColor",
  accent: null,           // color of the part that moves; null = color
  fill: null,             // duotone fill; null = follows the stroke
  fillOpacity: 0.16,
  flip: "none",           // none | horizontal | vertical | both
  rotate: 0,
  speed: 1,
  intensity: 1,           // 0 still, 1 as designed, 2 expressive
});

const REST = { x: 0, y: 0, rot: 0, kx: 0, ky: 0, bx: 0, by: 0, s: 1, sx: 1, sy: 1, o: 1, trim: 1, trim0: 0, fill: 0, w: 1 };
const GRID = 24, BASE = 1.5, ID = [1, 0, 0, 1, 0, 0];
const n3 = (v) => { const r = Math.round(v * 1000) / 1000; return Object.is(r, -0) ? 0 : r; };
const lerp = (a, b, t) => a + (b - a) * t;
const SHAPES = new Set(["x", "y", "rot", "kx", "ky", "bx", "by", "s", "sx", "sy"]); // scaled by intensity
const amplify = (t, v, intensity) => (t.fix || !SHAPES.has(t.k) ? v : REST[t.k] + (v - REST[t.k]) * intensity);

// ------------------------------------------------------------------ easing
export function bezier(curve, x) {
  if (x >= 1) return 1;
  if (x <= 0 || !curve.length) return 0; // an empty curve holds, then jumps
  const [x1, y1, x2, y2] = curve;
  const f = (a, b, t) => ((1 - 3 * b + 3 * a) * t + (3 * b - 6 * a)) * t * t + 3 * a * t;
  let lo = 0, hi = 1, t = x;
  for (let i = 0; i < 40; i++) { t = (lo + hi) / 2; if (f(x1, x2, t) < x) lo = t; else hi = t; }
  return f(y1, y2, t);
}

function keyValue(eases, keys, t) {
  if (t <= keys[0][0]) return keys[0][1];
  for (let i = 1; i < keys.length; i++) {
    const [b, vb, e] = keys[i], [a, va] = keys[i - 1];
    if (t < b) return lerp(va, vb, bezier(eases[e], (t - a) / (b - a)));
  }
  return keys[keys.length - 1][1];
}

// ------------------------------------------------------------------ poses
// A pose is everything that moves: one value per track, one geometry per part.
export function restPose(icon, state = 0) {
  return {
    vals: icon.tracks.map((t) => (t.v ? t.v[state] : null)),
    geo: icon.parts.map((p) => (p.gs ? p.gs[state] : p.g)),
  };
}

// A morph set may have a gesture of its own (`solo` long, tracks marked `g`), which performs without leaving its state.
export function gesturePose(lib, icon, ms, intensity = 1, state = 0) {
  const pose = restPose(icon, state);
  if ((icon.states && !icon.solo) || ms <= 0 || ms >= (icon.solo || icon.dur)) return pose;
  pose.vals = icon.tracks.map((t, i) => (icon.states && !t.g ? pose.vals[i] : amplify(t, keyValue(lib.eases, t.t, ms), intensity)));
  return pose;
}

// How long the change of state itself takes; a flourish may play on after it.
const morphSpan = (icon) => Math.max(...icon.tracks.map((t) => (t.w ? t.w[1] : 0)));

// Interruptible: `from` can be any pose, including one captured mid-flight.
// Tracks with keyframes are flourishes: they perform during every change and take over smoothly from the pose they find.
export function transitionPose(lib, icon, from, to, ms, backward = false, intensity = 1) {
  const target = restPose(icon, to), span = morphSpan(icon);
  const prog = (w) => {
    const [a, b] = backward ? [span - w[1], span - w[0]] : w;
    return bezier(lib.eases[w[2]], (ms - a) / (b - a));
  };
  const geoWindow = {};
  icon.tracks.forEach((t) => { if (t.k === "d") t.p.forEach((id) => { geoWindow[id] = t.w; }); });
  return {
    vals: icon.tracks.map((t, i) => (t.v ? lerp(from.vals[i], t.k === "rot" ? nearest(from.vals[i], target.vals[i]) : target.vals[i], prog(t.w))
      : t.t ? (t.g ? REST[t.k] : amplify(t, keyValue(lib.eases, t.t, ms), intensity)) + ((from.vals[i] ?? REST[t.k]) - REST[t.k]) * Math.max(0, 1 - ms / 140) : null)),
    geo: icon.parts.map((p, i) => (p.gs ? blend(from.geo[i], target.geo[i], prog(geoWindow[p.id] || [0, span, "io"])) : p.g)),
  };
}

// Turn the short way round: 270 to 0 is a quarter turn, not three.
const nearest = (a, b) => b - 360 * Math.round((b - a) / 360);

function blend(a, b, t) {
  return a.map((s, i) => s.dot
    ? { dot: s.dot.map((v, k) => lerp(v, b[i].dot[k], t)) }
    : { z: s.z, q: s.q, v: mixAll(s.v, b[i].v, t), ...(s.m && { m: mixAll(s.m, b[i].m, t) }), ...((s.t || b[i].t) && { t: [0, 1].map((k) => lerp((s.t || [0, 0])[k], (b[i].t || [0, 0])[k], t)) }), ...((s.e || b[i].e) && { e: [0, 1].map((k) => lerp((s.e || [1, 1])[k], (b[i].e || [1, 1])[k], t)) }) });
}
const mixAll = (a, b, t) => a.map((p, j) => p.map((v, k) => lerp(v, b[j][k], t)));

// ------------------------------------------------------------------ corners
// `own` means nothing else rounds these two edges, so the corner may use all of them.
function corner(p, prev, next, cfg, keep, turn, own = false) {
  let ax = prev[0] - p[0], ay = prev[1] - p[1], bx = next[0] - p[0], by = next[1] - p[1];
  const d1 = Math.hypot(ax, ay), d2 = Math.hypot(bx, by);
  const flat = keep ? { a: p, c1: p, c2: p, b: p } : null;
  if (d1 < 1e-6 || d2 < 1e-6) return flat;
  ax /= d1; ay /= d1; bx /= d2; by /= d2;
  const theta = Math.acos(Math.max(-1, Math.min(1, ax * bx + ay * by)));
  if (theta < 0.02 || theta > Math.PI - 0.02) return flat;
  let r = p[2] * cfg.roundness * (1 - 0.8 * cfg.serif);
  if (cfg.balance) {
    // Which diagonal a corner is on is judged on screen, so a shape that spins onto itself lands on the drawing it left.
    const ux = -(ax + bx), uy = -(ay + by), l = Math.hypot(ux, uy) || 1, c = Math.cos(turn), s = Math.sin(turn);
    const ox = c * ux - s * uy, oy = s * ux + c * uy;
    const k = cfg.balance * 2 * (ox / l) * (oy / l);
    r *= 1 + k * (k > 0 ? 0.9 : 1);
  }
  if (r < 0.001) return flat;
  // Acute corners may use less of their edges, so a play triangle stays a triangle however round it gets.
  const open = Math.max(0, Math.min(1, (theta - Math.PI / 3) / (Math.PI / 6)));
  const tan = Math.tan(theta / 2), lim = Math.min(d1, d2) * (own ? 1 : 0.27 + 0.23 * open);
  const t = Math.min(r / tan, lim), rr = t * tan;
  const h0 = (4 / 3) * Math.tan((Math.PI - theta) / 4) * rr;
  const d = Math.min(t * (1 + 0.6 * cfg.smoothing * (1 - cfg.cut)), lim);
  const h = Math.min((d - t + 0.75 * h0) / 0.75, d), q = d - h;
  const a = [p[0] + ax * d, p[1] + ay * d], b = [p[0] + bx * d, p[1] + by * d];
  return { a, b, c1: mix([p[0] + ax * q, p[1] + ay * q], mix(a, b, 1 / 3), cfg.cut), c2: mix([p[0] + bx * q, p[1] + by * q], mix(a, b, 2 / 3), cfg.cut) };
}
const mix = (a, b, t) => [lerp(a[0], b[0], t), lerp(a[1], b[1], t)];

// ------------------------------------------------------------------ the mono axis
// `m` is a second master of the drawing, made by tools/mono.py. Both are cut into the same pieces, traced, and mixed point by point.
const tight = (r) => Math.min(r, 0.45 + 0.4 * r);
const cellOf = (icon, cfg) => (cfg.mono && icon.cell ? icon.cell.map((c) => lerp(1, c, cfg.mono)) : [1, 1]);
const cellMatrix = ([x, y]) => (x === 1 && y === 1 ? ID : [x, 0, 0, y, 12 - 12 * x, 12 - 12 * y]);

function masters(s, cap) {
  const a = [], b = []; let pen = [0, 0];
  s.v.forEach((v, i) => {
    const m = s.m[i];
    if (v.length === 3) { a.push(v); b.push(m); pen = v; return; }
    let c = [pen, [v[0], v[1]], [v[2], v[3]], [v[4], v[5]]], t0 = 0; pen = c[3];
    for (let k = 0; k < m.length; k += 6) {
      const t = (m[k] - t0) / (1 - t0); let head = c; t0 = m[k];
      if (t < 1) {
        const p = mix(c[0], c[1], t), q = mix(c[1], c[2], t), r = mix(c[2], c[3], t), x = mix(p, q, t), y = mix(q, r, t), z = mix(x, y, t);
        head = [c[0], p, x, z]; c = [z, y, r, c[3]];
      }
      a.push([...head[1], ...head[2], ...head[3]]); b.push(m.slice(k + 1, k + 6));
    }
  });
  // An end that stops on another stroke is pulled back by its cap.
  const tuck = (p, next, k) => mix(p, next, Math.min(0.45, (k * cap) / Math.max(Math.hypot(next[0] - p[0], next[1] - p[1]), 1e-6)));
  if (s.t) {
    const n = b.length - 1, z = b[n], knee = z.length === 5;
    if (s.t[0]) b[0] = [...tuck(b[0], b[1], s.t[0]), b[0][2]];
    if (s.t[1]) { const q = tuck(tail(z), knee ? z : tail(b[n - 1]), s.t[1]); b[n] = knee ? [z[0], z[1], z[2], ...q] : [...q, z[2]]; }
  }
  return [a, b];
}

// Vertices with design radii -> path segments. `keep` emits every corner, so two poses share one command structure.
function segments(subs, cfg, keep, turn = 0, cell = [1, 1]) {
  return subs.flatMap((s) => {
    const mono = cfg.mono;
    if (s.dot) {
      // A dot is a square whose corners are as round as it is wide. A nib set down at an angle leaves a diamond.
      const [x, y, r] = s.dot, q = r * (0.5 + (0.5 * cfg.stroke) / BASE), c = q * lerp(1, 0.4, mono) * lerp(1, 0.6, cfg.cut);
      const u = q * Math.cos((cfg.serif * Math.PI) / 4), v = q * Math.sin((cfg.serif * Math.PI) / 4), at = (p, w) => [x + p / cell[0], y + w / cell[1], c];
      return trace([at(v - u, -u - v), at(u + v, v - u), at(u - v, u + v), at(-u - v, u - v)], true, cfg, keep, turn);
    }
    return cfg.serif > 0 && s.z && !s.q ? sag(line(s), cfg.serif, keep) : line(s);
  });
  function line(s) {
    const mono = cfg.mono;
    if (!(mono > 0)) return trace(s.v, !!s.z, cfg, keep, turn);
    if (!s.m) return trace(s.v.map((v) => (v.length === 3 ? [v[0], v[1], lerp(v[2], tight(v[2]), mono)] : v)), !!s.z, cfg, keep, turn);
    const [a, b] = masters(s, cfg.cap === "butt" ? 0 : cfg.stroke / 2), last = tail(a[a.length - 1]), closing = !!s.z && Math.hypot(last[0] - a[0][0], last[1] - a[0][1]) > 1e-3;
    const from = trace(a, !!s.z, cfg, true, turn, closing, true), to = trace(b, !!s.z, cfg, true, turn, closing, true);
    const out = from.map(([c, ...p], i) => [c, ...p.map((q, k) => mix(q, to[i][k + 1], mono))]);
    return keep ? out : tidy(out);
  }
}

// The straight sides of a closed shape give a little, which draws its corners out to points.
function sag(segs, serif, keep) {
  let area = 0, pen = [0, 0], start = pen, lo = [99, 99], hi = [-99, -99];
  for (const [c, ...p] of segs) { if (!p.length) continue; const q = p[p.length - 1]; lo = lo.map((v, i) => Math.min(v, q[i])); hi = hi.map((v, i) => Math.max(v, q[i])); if (c === "M") start = q; else area += pen[0] * q[1] - pen[1] * q[0]; pen = q; }
  area += pen[0] * start[1] - pen[1] * start[0];
  const most = Math.min(0.6, (0.035 * Math.abs(area)) / Math.max(1e-6, Math.hypot(hi[0] - lo[0], hi[1] - lo[1]))); // thin shapes give less
  const out = [], line = (p) => {
    const dx = p[0] - pen[0], dy = p[1] - pen[1], l = Math.hypot(dx, dy), d = l < 1e-6 ? 0 : ((area < 0 ? 1 : -1) * serif * Math.min(most, 0.055 * Math.max(0, l - 1.2)) * (4 / 3)) / l;
    if (d || keep) { const by = (t) => [pen[0] + dx * t + dy * d, pen[1] + dy * t - dx * d]; out.push(["C", by(1 / 3), by(2 / 3), p]); } else out.push(["L", p]);
    pen = p;
  };
  for (const s of segs) {
    if (s[0] === "L") line(s[1]);
    else if (s[0] === "Z") { if (Math.hypot(pen[0] - start[0], pen[1] - start[1]) > 1e-3) line(start); out.push(s); }
    else { out.push(s); pen = s[s.length - 1]; }
  }
  return out;
}

// ------------------------------------------------------------------ the serif axis
// The pen is an ellipse held at an angle. Strokes are drawn in the pen's own space, where it is round, and mapped back.
const NIB = (-25 * Math.PI) / 180;
const heavy = (serif) => 1 + 0.3 * serif;
function nib(serif, inverse = false) {
  const q = (1 - 0.55 * serif) / heavy(serif), k = inverse ? 1 / q : q, c = Math.cos(NIB), s = Math.sin(NIB);
  return [c * c + k * s * s, (1 - k) * c * s, (1 - k) * c * s, s * s + k * c * c, 0, 0];
}

// How far the wedges on both ends of a line have grown while it is being drawn: they need some line to stand on, and its true end.
function wedgesAt(t0, t1) {
  const at = (v, n) => Math.max(0, Math.min(1, v / n));
  return t0 > t1 + 1e-6 ? [at(t1, 0.3), at(1 - t0, 0.3)] : [(1 - at(t0, 0.2)) * at(t1 - t0, 0.3), (1 - at(1 - t1, 0.2)) * at(t1 - t0, 0.3)];
}

// Wedges on the free ends of open lines. `shown` fades the first and the last end while a line is being drawn.
function serifs(segs, subs, w, serif, shown = [1, 1]) {
  const runs = [], N = nib(serif), W = w * heavy(serif), out = [];
  for (const s of segs) { if (s[0] === "M") runs.push([]); runs[runs.length - 1].push(s); }
  // Half the width of the pen, measured along a direction.
  const reach = ([x, y]) => (Math.hypot(N[0] * x + N[1] * y, N[2] * x + N[3] * y) * W) / 2;
  runs.forEach((run, i) => {
    if (run[run.length - 1][0] === "Z" || !subs[i] || !subs[i].v) return;
    const pts = run.flatMap(([, ...p]) => p), z = pts.length - 1;
    const seam = Math.hypot(pts[z][0] - pts[0][0], pts[z][1] - pts[0][1]) < 0.1;
    for (const end of [0, 1]) {
      const room = seam ? 0 : subs[i].e ? subs[i].e[end] : 1, k = serif * room * shown[end];
      const e = pts[end ? z : 0]; let from = null;
      for (let j = 1; j <= z && !from; j++) { const q = pts[end ? z - j : j]; if (Math.hypot(q[0] - e[0], q[1] - e[1]) > 0.02) from = q; }
      if (!from) from = [e[0] - 1, e[1]];
      const l = Math.hypot(e[0] - from[0], e[1] - from[1]), d = [(e[0] - from[0]) / l, (e[1] - from[1]) / l], n = [-d[1], d[0]];
      const h = reach(n) * 0.98, tip = reach(d) * Math.min(1, k * 12), back = -2.2 * W * k, wide = h + 0.9 * W * k;
      const at = (a, b) => [e[0] + d[0] * a + n[0] * b, e[1] + d[1] * a + n[1] * b];
      out.push(["M", at(back, h)], ["C", at(back * 0.35, h), at(tip - 0.2 * W * k, h + (wide - h) * 0.35), at(tip + 0.16 * W * k, wide)], ["L", at(tip, 0)],
        ["L", at(tip + 0.16 * W * k, -wide)], ["C", at(tip - 0.2 * W * k, -h - (wide - h) * 0.35), at(back * 0.35, -h), at(back, -h)], ["Z"]);
    }
  });
  return out;
}

// Where a vertex, knee or curve ends.
const tail = (p) => (p.length === 3 ? p : [...p.slice(-2), 0]);

// Drops lines and corners that have shrunk to a point.
function tidy(segs) {
  let pen = [0, 0];
  return segs.filter(([c, ...p]) => { const still = (c === "L" || c === "C") && p.every((q) => Math.hypot(q[0] - pen[0], q[1] - pen[1]) < 1e-6); if (p.length) pen = p[p.length - 1]; return !still; });
}

function trace(v, closed, cfg, keep, turn, closing = null, wide = false) {
  const out = [], n = v.length, last = tail(v[n - 1]);
  closing ??= closed && Math.hypot(last[0] - v[0][0], last[1] - v[0][1]) > 1e-3;
  const at = (i) => {
    if (v[i].length !== 3) return null;
    const inc = i > 0 ? tail(v[i - 1]) : closing ? last : null;
    const next = i < n - 1 ? (v[i + 1].length === 3 ? v[i + 1] : null) : closing ? v[0] : null;
    return inc && next ? corner(v[i], inc, next, cfg, keep, turn) : null;
  };
  const c0 = at(0);
  let pen = c0 ? c0.b : v[0];
  // Two corners that use up a whole edge leave a zero-length line between them; skip it.
  const line = (p) => { const still = Math.hypot(p[0] - pen[0], p[1] - pen[1]) < 1e-6; pen = p; if (keep || !still) out.push(["L", p]); };
  const turnAt = (c) => { line(c.a); out.push(["C", c.c1, c.c2, c.b]); pen = c.b; };
  out.push(["M", pen]);
  for (let i = 1; i < n; i++) {
    const p = v[i], end = tail(p);
    if (p.length === 6) { if (wide) line(pen); out.push(["C", [p[0], p[1]], [p[2], p[3]], end]); pen = end; if (wide) line(end); continue; }
    if (p.length === 5) { turnAt(corner(p, tail(v[i - 1]), end, cfg, true, turn, true)); line(end); continue; }
    const c = at(i);
    if (c) turnAt(c); else line(p);
  }
  if (c0) turnAt(c0);
  if (closed) out.push(["Z"]);
  return out;
}

// Bows a path. Points move sideways with the square of their distance from the root, so the root holds and the tip whips.
// `bends` are [axis, amount at 10 units, x, y]. Straight lines become curves.
function bend(segs, bends) {
  const out = []; let pen = [0, 0], start = pen;
  const shift = (p, near) => { // `near` is the end point a handle belongs to; following its tangent keeps joins smooth
    let dx = 0, dy = 0;
    for (const [axis, v, ax, ay] of bends) {
      const i = axis === "bx" ? 1 : 0, o = i ? ay : ax, a = (near || p)[i] - o, d = (v * (a * a + 2 * a * (p[i] - (near || p)[i]))) / 100;
      if (i) dx += d; else dy += d;
    }
    return [p[0] + dx, p[1] + dy];
  };
  const curve = (a, b, p) => { out.push(["C", shift(a, pen), shift(b, p), shift(p)]); pen = p; };
  const line = (p) => curve([lerp(pen[0], p[0], 1 / 3), lerp(pen[1], p[1], 1 / 3)], [lerp(pen[0], p[0], 2 / 3), lerp(pen[1], p[1], 2 / 3)], p);
  for (const [c, a, b, p] of segs) {
    if (c === "M") { pen = start = a; out.push(["M", shift(a)]); }
    else if (c === "L") line(a);
    else if (c === "C") curve(a, b, p);
    else { if (Math.hypot(pen[0] - start[0], pen[1] - start[1]) > 1e-3) line(start); out.push(["Z"]); }
  }
  return out;
}

// Parts are deformed here, not in the renderer, so a squashed shape keeps an even stroke.
function shape(subs, cfg, keep = false, m = ID, bends = null, turn = 0, cell = [1, 1]) {
  let segs = segments(subs, cfg, keep, turn, cell);
  if (bends && bends.length) segs = bend(segs, bends);
  return moved(segs, m);
}
const moved = (segs, m) => segs.map(([c, ...p]) => [c, ...p.map((q) => [m[0] * q[0] + m[2] * q[1] + m[4], m[1] * q[0] + m[3] * q[1] + m[5]])]);
const written = (segs) => segs.map(([c, ...p]) => c + p.map((q) => `${n3(q[0])} ${n3(q[1])}`).join(" ")).join("");
export const pathData = (...args) => written(shape(...args));

// ------------------------------------------------------------------ matrices
const mul = (m, n) => [
  m[0] * n[0] + m[2] * n[1], m[1] * n[0] + m[3] * n[1], m[0] * n[2] + m[2] * n[3],
  m[1] * n[2] + m[3] * n[3], m[0] * n[4] + m[2] * n[5] + m[4], m[1] * n[4] + m[3] * n[5] + m[5],
];
const about = (m, [x, y]) => mul(mul([1, 0, 0, 1, x, y], m), [1, 0, 0, 1, -x, -y]);
function layer(k, v, at) {
  switch (k) {
    case "x": return [1, 0, 0, 1, v, 0];
    case "y": return [1, 0, 0, 1, 0, v];
    case "rot": { const a = (v * Math.PI) / 180, c = Math.cos(a), s = Math.sin(a); return about([c, s, -s, c, 0, 0], at); }
    case "kx": return about([1, 0, Math.tan((v * Math.PI) / 180), 1, 0, 0], at);
    case "ky": return about([1, Math.tan((v * Math.PI) / 180), 0, 1, 0, 0], at);
    case "s": return about([v, 0, 0, v, 0, 0], at);
    case "sx": return about([v, 0, 0, 1, 0, 0], at);
    case "sy": return about([1, 0, 0, v, 0, 0], at);
  }
}

// ------------------------------------------------------------------ paint operations
export function resolve(icon, pose, config, opts = {}) {
  const cfg = { ...defaults, ...config }, keep = !!opts.keep, tracksOnly = !!opts.untransformed;
  const solid = cfg.variant === "solid", duo = cfg.variant === "duotone";
  const index = Object.fromEntries(icon.parts.map((p, i) => [p.id, i])), cell = cellOf(icon, cfg), root = cellMatrix(cell);
  const state = icon.parts.map((p, i) => {
    const st = { m: root, grow: 1, gone: false, o: p.hidden ? 0 : 1, trim: 1, trim0: 0, fill: null, w: 1 }, bends = []; let turn = 0;
    icon.tracks.forEach((t, k) => {
      if (!t.p.includes(p.id) || t.k === "d") return;
      let v = pose.vals[k];
      if (v === null || v === undefined) v = t.k === "o" ? st.o : REST[t.k];
      if (tracksOnly) { if (t.k === "fill") st.fill = v; return; }
      if (t.k === "bx" || t.k === "by") { if (v) bends.push([t.k, v, t.at[0], t.at[1]]); }
      else if (t.k === "o" || t.k === "trim" || t.k === "trim0" || t.k === "fill" || t.k === "w") st[t.k] = v;
      else {
        st.m = mul(st.m, layer(t.k, v, t.at));
        if (t.k === "rot" && t.fix) turn += (v * Math.PI) / 180;
        if (t.k === "s") st.grow *= Math.min(1, Math.abs(v)); // shrinking thins a line, swelling must not fatten it
        if ("s sx sy".split(" ").includes(t.k) && Math.abs(v) < 0.02) st.gone = true;
      }
    });
    if (st.gone) st.o = 0;
    st.path = shape(pose.geo[i], cfg, keep, st.m, bends, turn, cell); st.d = written(st.path);
    if (cfg.serif > 0) st.penned = written(moved(st.path, nib(cfg.serif, true)));
    return st;
  });
  const ops = [];
  icon.parts.forEach((p, i) => {
    const st = state[i], paint = p.accent ? "accent" : "color";
    const w = cfg.stroke * (p.thin ? cfg.detail : 1) * st.w * st.grow;
    const inside = p.clip || (!solid && (cfg.roundness > 1 || cfg.balance || cfg.serif > 0) && p.in);
    const clip = Array.isArray(p.clip) ? { d: rectPath(p.clip, root) } : inside ? { d: state[index[inside]].d, of: inside } : null;
    const base = { part: p.id, d: st.d, clip, erase: false, paint, alpha: st.o, t0: 0, t1: 1 };
    const stroke = (o) => {
      // trim0 ahead of trim is a gap that travels along the line: both ends of it are drawn.
      let t0 = st.trim0, t1 = st.trim;
      if (t0 > t1 + 1e-6) { if (t1 < 0.002) t1 = 1; else if (t0 > 0.998) t0 = 0; }
      const alpha = Math.abs(t1 - t0) < 0.002 ? 0 : st.o;
      if (!(cfg.serif > 0) || o.w) return void ops.push({ ...base, mode: "stroke", w, t0, t1, ...o, ...(o.w && cfg.serif > 0 && { w: o.w + w * 0.3 * cfg.serif }), alpha });
      ops.push({ ...base, d: st.penned, nib: true, mode: "stroke", w: w * heavy(cfg.serif), t0, t1, ...o, alpha });
      if (!pose.geo[i].some((s) => s.v && !s.z)) return;
      const shown = wedgesAt(t0, t1);
      ops.push({ ...base, d: written(serifs(st.path, pose.geo[i], w, cfg.serif, shown)), ends: true, mode: "fill", ...o, alpha });
    };
    const fill = (o) => ops.push({ ...base, mode: "fill", ...o });
    const closed = p.role !== "line" && p.role !== "detail";
    if (p.halo) {
      // A closed shape simply covers what is behind it. Only the solid variant, where both are one color, needs a gap.
      if (closed) fill({ erase: true });
      if (!closed || solid) stroke({ erase: true, w: (p.role === "body" || !closed ? w : 0) + cfg.gap * 2 * st.grow });
    }
    switch (p.role) {
      case "body": {
        // In a state set, `fill` decides what is filled; in a gesture it only adds to the variant.
        const own = st.fill !== null && (!!icon.states || !solid);
        const a = Math.max(solid && !own ? 1 : 0, duo ? cfg.fillOpacity : 0, st.fill || 0);
        if (a > 0 || own) {
          const strong = a > cfg.fillOpacity || !duo;
          fill({ alpha: st.o * a, paint: strong ? paint : p.accent && cfg.accent ? "accent" : "fill" });
        }
        stroke({});
        break;
      }
      case "line": stroke({}); break;
      case "detail": stroke({ erase: solid }); break;
      case "dot": case "fill": fill({}); break;
      case "pip": case "glyph": fill({ erase: solid }); break;
      case "tint": if (duo) fill({ paint: "fill", alpha: st.o * cfg.fillOpacity }); break;
    }
  });
  return ops;
}
const rectPath = ([x, y, w, h], [a, , , d, e, f]) => {
  const [l, r] = [x, x + w].map((v) => n3(a * v + e)), [t, b] = [y, y + h].map((v) => n3(d * v + f));
  return `M${l} ${t}L${r} ${t}L${r} ${b}L${l} ${b}Z`;
};

// ------------------------------------------------------------------ SVG tree
export function strokeStyle(cfg) {
  const flat = cfg.roundness < 0.15 || cfg.mono >= 0.5, sharp = flat || cfg.serif >= 0.5;
  return { cap: cfg.cap === "auto" ? (flat ? "square" : "round") : cfg.cap, join: sharp ? "miter" : "round" };
}
const matrixText = (m) => (m.every((v, i) => Math.abs(v - ID[i]) < 1e-7) ? null : `matrix(${m.map((v) => Math.round(v * 1e5) / 1e5).join(" ")})`);

function opAttrs(op, cfg) {
  const color = op.erase ? "#000" : op.paint === "accent" ? cfg.accent || cfg.color : op.paint === "fill" ? cfg.fill || cfg.color : cfg.color;
  const a = { d: op.d, transform: op.nib ? matrixText(nib(cfg.serif)) : null };
  if (op.mode === "fill") { a.fill = color; a["fill-rule"] = "evenodd"; }
  else {
    a.stroke = color; a["stroke-width"] = n3(op.w);
    const len = op.t1 - op.t0, dashed = len < 0.999 && op.alpha > 0;
    a.pathLength = dashed ? 1 : null;
    a["stroke-dasharray"] = !dashed ? null : len < 0 ? `${n3(op.t1)} ${n3(-len)} ${n3(1 - op.t0)} 2` : `${n3(len)} 2`;
    a["stroke-dashoffset"] = dashed && op.t0 && len > 0 ? n3(-op.t0) : null;
  }
  a.opacity = op.alpha < 0.999 ? n3(op.alpha) : null;
  return a;
}

// Erases become masks over everything painted before them. Returns plain nodes; `ref` marks the node an op drives.
export function buildTree(ops, cfg, uid, wrap = (op, node) => node) {
  let nodes = [];
  const defs = []; let ids = 0;
  const leaf = (op, i) => {
    let node = wrap(op, { tag: "path", attrs: opAttrs(op, cfg), ref: i });
    if (op.clip) {
      const id = `${uid}c${ids++}`;
      const cp = { tag: "path", attrs: { d: op.clip.d }, clipRef: i };
      defs.push({ tag: "clipPath", attrs: { id }, children: [wrap({ part: op.clip.of, clip: true }, cp)] });
      node = { tag: "g", attrs: { "clip-path": `url(#${id})` }, children: [node] };
    }
    return node;
  };
  for (let i = 0; i < ops.length; i++) {
    if (!ops[i].erase) { nodes.push(leaf(ops[i], i)); continue; }
    const cuts = [];
    while (i < ops.length && ops[i].erase) { cuts.push(leaf(ops[i], i)); i++; }
    i--;
    if (!nodes.length) continue;
    const id = `${uid}m${ids++}`;
    defs.push({ tag: "mask", attrs: { id, maskUnits: "userSpaceOnUse", x: -12, y: -12, width: 48, height: 48 }, children: [{ tag: "path", attrs: { d: "M-12-12H36V36H-12Z", fill: "#fff" } }, ...cuts] });
    nodes = [{ tag: "g", attrs: { mask: `url(#${id})` }, children: nodes }];
  }
  const t = rootTransform(cfg);
  if (t) nodes = [{ tag: "g", attrs: { transform: t }, children: nodes }];
  return defs.length ? [{ tag: "defs", attrs: {}, children: defs }, ...nodes] : nodes;
}

export function rootTransform(cfg) {
  const fx = cfg.flip === "horizontal" || cfg.flip === "both", fy = cfg.flip === "vertical" || cfg.flip === "both";
  if (!fx && !fy && !(cfg.rotate % 360)) return null;
  let m = about([fx ? -1 : 1, 0, 0, fy ? -1 : 1, 0, 0], [12, 12]);
  m = mul(layer("rot", cfg.rotate, [12, 12]), m);
  return matrixText(m);
}

const esc = (s) => String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/"/g, "&quot;");
export function serialize(node) {
  const a = Object.entries(node.attrs).filter(([, v]) => v !== null && v !== undefined).map(([k, v]) => ` ${k}="${esc(v)}"`).join("");
  return node.children ? `<${node.tag}${a}>${node.children.map(serialize).join("")}</${node.tag}>` : `<${node.tag}${a}/>`;
}

function hash(s) { let h = 5381; for (let i = 0; i < s.length; i++) h = ((h * 33) ^ s.charCodeAt(i)) >>> 0; return h.toString(36); }
const uidFor = (icon, cfg, extra) => `o${hash([icon.id, extra, cfg.variant, n3(cfg.stroke), n3(cfg.roundness), n3(cfg.balance), n3(cfg.gap), ...(cfg.mono || cfg.cut ? [n3(cfg.mono), n3(cfg.cut)] : []), ...(cfg.serif ? [`s${n3(cfg.serif)}`] : [])].join("|"))}`;

export function svgOpen(cfg, label) {
  const st = strokeStyle(cfg), s = n3(cfg.size);
  return `<svg xmlns="http://www.w3.org/2000/svg" width="${s}" height="${s}" viewBox="0 0 ${GRID} ${GRID}" fill="none" stroke-linecap="${st.cap}" stroke-linejoin="${st.join}"${label ? ` role="img" aria-label="${esc(label)}"` : ' aria-hidden="true"'}>`;
}

export function toSVG(icon, stateIndex = 0, config = {}, label = null) {
  const cfg = { ...defaults, ...config };
  const ops = resolve(icon, restPose(icon, stateIndex), cfg).filter((o) => o.alpha > 0);
  return svgOpen(cfg, label) + buildTree(ops, cfg, uidFor(icon, cfg, stateIndex)).map(serialize).join("") + "</svg>";
}

// ------------------------------------------------------------------ self-contained animated SVG
// One state of a set with its own gesture, as an icon by itself: the quarter turn goes into the drawing and into the motion.
function turned(icon, state) {
  const turn = (id) => { const t = icon.tracks.find((q) => q.v && q.k === "rot" && q.p.includes(id)); return t ? { q: (((t.v[state] / 90) % 4) + 4) % 4, at: t.at } : { q: 0, at: [12, 12] }; };
  const spin = ({ q, at: [cx, cy] }, x, y) => { let a = x - cx, b = y - cy; for (let i = 0; i < q; i++) [a, b] = [-b, a]; return [cx + a, cy + b]; };
  const row = (t, v) => [...spin(t, v[0], v[1]), v[2]];
  const curve = (t, v) => [...spin(t, v[0], v[1]), ...spin(t, v[2], v[3]), ...spin(t, v[4], v[5])];
  const knees = (t, m) => { const out = []; for (let i = 0; i < m.length; i += 6) out.push(m[i], ...spin(t, m[i + 1], m[i + 2]), m[i + 3], ...spin(t, m[i + 4], m[i + 5])); return out; };
  return {
    ...icon, id: icon.states[state], states: undefined, solo: undefined, dur: icon.solo,
    parts: icon.parts.map((p) => {
      const t = turn(p.id);
      return { ...p, g: p.g.map((s) => (s.dot ? { ...s, dot: row(t, s.dot) } : { ...s, v: s.v.map((v) => (v.length === 3 ? row(t, v) : curve(t, v))), ...(s.m && { m: s.m.map((m) => (m.length === 3 ? row(t, m) : knees(t, m))) }) })) };
    }),
    tracks: icon.tracks.filter((t) => t.g).map((t) => {
      const a = turn(t.p[0]), odd = a.q % 2 === 1, flip = (t.k === "x" && a.q > 1) || (t.k === "y" && (a.q === 1 || a.q === 2));
      const k = odd ? { x: "y", y: "x", sx: "sy", sy: "sx" }[t.k] || t.k : t.k;
      return { ...t, k, ...(t.at && { at: spin(a, ...t.at) }), t: flip ? t.t.map(([ms, v, e]) => [ms, v ? -v : 0, e]) : t.t };
    }),
  };
}

const lean = (deg, k) => (k === 1 ? deg : (Math.atan(Math.tan((deg * Math.PI) / 180) * k) * 180) / Math.PI);
// Every track is one <g> with one CSS animation, so tracks compose instead of overwriting each other.
export function toAnimatedSVG(lib, icon, config = {}, { trigger = "loop", rest = 1100, label = null, state = 0 } = {}) {
  if (icon.solo) icon = turned(icon, state);
  const cfg = { ...defaults, ...config }, uid = uidFor(icon, cfg, "a" + trigger);
  const cell = cellOf(icon, cfg), [cx, cy] = cell, root = cellMatrix(cell), even = cx === 1 && cy === 1;
  const D = icon.dur / cfg.speed, looped = trigger === "loop";
  const seqLen = icon.states ? icon.states.length * (rest + D) : D + (looped ? rest : 0), span = morphSpan(icon);
  const timeline = (t) => {
    const keys = t.t && t.t.map(([ms, v, e]) => [ms / cfg.speed, amplify(t, v, cfg.intensity), e]);
    if (!icon.states) return keys;
    if (keys) { // a flourish performs once per change
      const all = [[0, REST[t.k], "l"]];
      icon.states.forEach((_, i) => { const at = rest + i * (rest + D); keys.forEach(([ms, v, e], q) => all.push([at + ms, v, q ? e : "l"])); });
      return all;
    }
    const out = [], n = icon.states.length; let clock = 0;
    for (let i = 0; i < n; i++) {
      const j = (i + 1) % n, back = j < i, w = back ? [span - t.w[1], span - t.w[0]] : t.w, val = (k) => (t.v ? t.v[k] : k);
      clock += rest;
      out.push([clock + w[0] / cfg.speed, val(i), "l"], [clock + w[1] / cfg.speed, val(j), t.w[2]]);
      clock += D;
    }
    out.unshift([0, val0(t), "l"]);
    return out;
  };
  const val0 = (t) => (t.v ? t.v[0] : 0);
  const css = [], dur = `${n3(seqLen / 1000)}s`, iter = looped || icon.states ? "infinite" : "1";
  const prop = { x: (v) => `transform:translateX(${n3(v * cx)}px)`, y: (v) => `transform:translateY(${n3(v * cy)}px)`,
    // In a fitted cell a turn happens in the space of the drawing, so a shape that spins onto itself still does.
    rot: (v) => (even ? `transform:rotate(${n3(v)}deg)` : `transform:scale(${n3(cx)},${n3(cy)}) rotate(${n3(v)}deg) scale(${n3(1 / cx)},${n3(1 / cy)})`),
    kx: (v) => `transform:skewX(${n3(lean(v, cx / cy))}deg)`, ky: (v) => `transform:skewY(${n3(lean(v, cy / cx))}deg)`, s: (v) => `transform:scale(${n3(v)})`, sx: (v) => `transform:scaleX(${n3(v)})`, sy: (v) => `transform:scaleY(${n3(v)})`, o: (v) => `opacity:${n3(v)}` };
  const frames = (name, keys, fn) => {
    const body = keys.map(([ms, v], i) => {
      const e = keys[i + 1] && keys[i + 1][2], b = e && lib.eases[e];
      return `${n3((ms / seqLen) * 100)}%{${fn(v)}${b ? `;animation-timing-function:${b.length ? `cubic-bezier(${b.join(",")})` : "step-end"}` : ""}}`;
    });
    const lastKey = keys[keys.length - 1];
    if (lastKey[0] < seqLen - 0.5) body.push(`100%{${fn(lastKey[1])}}`);
    return `@keyframes ${name}{${body.join("")}}`;
  };
  const rule = (cls, name, extra = "") => {
    const sel = trigger === "hover" && !icon.states ? `svg:hover .${cls},:is(button,a):hover .${cls}` : `.${cls}`;
    css.push(`.${cls}{${extra}}`, `${sel}{animation:${name} ${dur} ${iter} both}`);
  };
  icon.tracks.forEach((t, k) => {
    if (t.k === "d") return;
    const keys = timeline(t), c = `${uid}t${k}`;
    if (prop[t.k]) { css.push(frames(c, keys, prop[t.k])); rule(c, c, (t.at ? `transform-box:view-box;transform-origin:${n3(t.at[0] * cx + root[4])}px ${n3(t.at[1] * cy + root[5])}px;` : "") + (t.k === "o" && icon.parts.some((p) => t.p.includes(p.id) && p.hidden) ? "opacity:0;" : "")); }
  });
  icon.parts.forEach((p, i) => {
    const mine = (k) => icon.tracks.find((t) => t.k === k && t.p.includes(p.id));
    const a = mine("trim"), b = mine("trim0"), f = mine("fill"), w = mine("w");
    if (a || b) {
      const ka = a && timeline(a), kb = b && timeline(b);
      const keys = a && b ? sampled([kb, ka]) : (ka || kb).map(([ms, v, e]) => [ms, a ? [0, v] : [v, 1], e]);
      css.push(frames(`${uid}d${i}`, keys, ([t0, t1]) => {
        const len = t1 - t0, gap = len < -1e-6; // four values throughout, so the browser can interpolate them
        const dash = gap ? `${n3(t1)} ${n3(-len)} ${n3(1 - t0)} 2` : a && b ? `${n3(len)} 2 0 2` : `${n3(len)} 2`;
        return `stroke-dasharray:${dash};stroke-dashoffset:${gap ? 0 : n3(-t0)};stroke-opacity:${Math.abs(len) < 0.002 ? 0 : 1}`;
      }));
      rule(`${uid}d${i}`, `${uid}d${i}`);
      if (cfg.serif > 0) { // the wedges stay away until the line has reached them
        css.push(frames(`${uid}e${i}`, sampled([kb || [[0, 0, "l"]], ka || [[0, 1, "l"]]]), ([t0, t1]) => `opacity:${n3(Math.min(...wedgesAt(t0, t1)))}`));
        rule(`${uid}e${i}`, `${uid}e${i}`);
      }
    }
    if (f) { css.push(frames(`${uid}f${i}`, timeline(f), (v) => `fill-opacity:${n3(Math.max(v, cfg.variant === "duotone" ? cfg.fillOpacity : 0))}`)); rule(`${uid}f${i}`, `${uid}f${i}`); }
    if (w) { css.push(frames(`${uid}w${i}`, timeline(w), (v) => `stroke-width:${n3(v * cfg.stroke * (p.thin ? cfg.detail : 1))}`)); rule(`${uid}w${i}`, `${uid}w${i}`); }
  });
  // Several tracks on one attribute: a key wherever any of them has one, and every 20 ms while something moves.
  function sampled(lines) {
    const marks = [...new Set(lines.flatMap((k) => k.map((q) => Math.round(q[0] * 1000) / 1000)))].sort((x, y) => x - y), out = [];
    const at = (ms) => lines.map((k) => keyValue(lib.eases, k, ms)), still = (x, y) => x.every((v, i) => Math.abs(v - y[i]) < 1e-9);
    marks.forEach((ms, i) => {
      if (i) {
        const a = marks[i - 1], n = Math.max(1, Math.ceil((ms - a) / 20)), mid = at((a + ms) / 2), from = at(a);
        if (still(from, mid)) { if (ms - a > 0.01 && !still(from, at(ms))) out.push([ms - 0.01, from, "l"]); }
        else for (let q = 1; q < n; q++) { const x = a + ((ms - a) * q) / n; out.push([x, at(x), "l"]); }
      }
      out.push([ms, at(ms), "l"]);
    });
    return out;
  }
  const bendsOf = (p) => icon.tracks.filter((t) => (t.k === "bx" || t.k === "by") && t.p.includes(p.id));
  const smil = (p, op) => {
    const bent = bendsOf(p), pen = op.nib ? nib(cfg.serif, true) : ID, w = cfg.stroke * (p.thin ? cfg.detail : 1);
    const draw = (subs, bends) => { const path = shape(subs, cfg, true, root, bends, 0, cell); return written(op.ends ? serifs(path, subs, w, cfg.serif) : op.nib ? moved(path, pen) : path); };
    if (bent.length) {
      const keys = sampled(bent.map(timeline));
      if (keys[keys.length - 1][0] < seqLen - 0.5) keys.push([seqLen, bent.map(() => 0), "l"]);
      const path = (v) => draw(p.g || p.gs[0], bent.map((t, i) => [t.k, v[i], t.at[0], t.at[1]]));
      const attrs = { attributeName: "d", dur, repeatCount: looped || icon.states ? "indefinite" : "1", keyTimes: keys.map((q) => n3(Math.min(1, q[0] / seqLen))).join(";"), values: keys.map((q) => path(q[1])).join(";") };
      if (trigger === "hover" && !icon.states) attrs.begin = `${uid}.mouseenter`;
      return { tag: "animate", attrs };
    }
    if (!p.gs) return null;
    const t = icon.tracks.find((q) => q.k === "d" && q.p.includes(p.id)) || { k: "d", w: [0, span, "io"] };
    const keys = timeline(t); keys.push([seqLen, 0, "l"]);
    return { tag: "animate", attrs: { attributeName: "d", dur, repeatCount: "indefinite", calcMode: "spline", keyTimes: keys.map((q) => n3(Math.min(1, q[0] / seqLen) * 1) || 0).join(";"), keySplines: keys.slice(1).map((q) => lib.eases[q[2]].map((v) => Math.max(0, Math.min(1, v))).join(" ")).join(";"), values: keys.map((q) => draw(p.gs[q[1]], null)).join(";") } };
  };
  const wrap = (op, node) => {
    const i = icon.parts.findIndex((p) => p.id === op.part);
    if (i < 0) return node;
    if (op.clip === true) { // clipPath may not contain <g>, so a moving clip source carries its one track itself
      const k = icon.tracks.findIndex((t) => prop[t.k] && t.k !== "o" && t.p.includes(op.part));
      if (k >= 0) node.attrs.class = `${uid}t${k}`;
      return node;
    }
    const p = icon.parts[i], cls = [], mine = (k) => icon.tracks.some((t) => t.k === k && t.p.includes(p.id));
    if (op.mode === "stroke" && (mine("trim") || mine("trim0"))) { cls.push(`${uid}d${i}`); node.attrs.pathLength = 1; }
    if (op.mode === "fill" && op.track) cls.push(`${uid}f${i}`);
    if (op.mode === "stroke" && mine("w") && !op.erase) cls.push(`${uid}w${i}`);
    if (op.ends && (mine("trim") || mine("trim0"))) cls.push(`${uid}e${i}`);
    if (cls.length === 1) node.attrs.class = cls[0];
    const anim = smil(p, op); if (anim) node.children = [anim];
    if (cls.length > 1) cls.forEach((c, k) => { if (!k) node.attrs.class = c; else node = { tag: "g", attrs: { class: c }, children: [node] }; });
    for (let k = icon.tracks.length - 1; k >= 0; k--) {
      const t = icon.tracks[k];
      if (prop[t.k] && t.p.includes(p.id)) node = { tag: "g", attrs: { class: `${uid}t${k}` }, children: [node] };
    }
    return node;
  };
  // Neutral pose: tracks supply all motion, so parts are drawn unhidden and untrimmed.
  const pose = restPose(icon);
  const ops = resolve({ ...icon, parts: icon.parts.map((p) => ({ ...p, hidden: icon.tracks.some((t) => t.k === "o" && t.p.includes(p.id)) ? 0 : p.hidden })) }, pose, cfg, { keep: true, untransformed: true })
    .map((o) => { const tr = (icon.states || cfg.variant !== "solid") && o.mode === "fill" && icon.parts.find((p) => p.id === o.part).role === "body" && icon.tracks.some((t) => t.k === "fill" && t.p.includes(o.part)); return tr ? { ...o, track: true, alpha: 1 } : o; });
  const tree = buildTree(ops, cfg, uid, wrap).map(serialize).join("");
  const open = trigger === "hover" && icon.parts.some((p) => bendsOf(p).length) ? svgOpen(cfg, label).replace("<svg ", `<svg id="${uid}" `) : svgOpen(cfg, label);
  return `${open}<style>${css.filter((c) => !c.endsWith("{}")).join("")}@media(prefers-reduced-motion:reduce){[class^="${uid}"]{animation:none!important}}</style>${tree}</svg>`;
}
export { opAttrs };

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

export function gesturePose(lib, icon, ms, intensity = 1) {
  const pose = restPose(icon);
  if (icon.states || ms <= 0 || ms >= icon.dur) return pose;
  pose.vals = icon.tracks.map((t) => amplify(t, keyValue(lib.eases, t.t, ms), intensity));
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
      : t.t ? amplify(t, keyValue(lib.eases, t.t, ms), intensity) + ((from.vals[i] ?? REST[t.k]) - REST[t.k]) * Math.max(0, 1 - ms / 140) : null)),
    geo: icon.parts.map((p, i) => (p.gs ? blend(from.geo[i], target.geo[i], prog(geoWindow[p.id] || [0, span, "io"])) : p.g)),
  };
}

// Turn the short way round: 270 to 0 is a quarter turn, not three.
const nearest = (a, b) => b - 360 * Math.round((b - a) / 360);

function blend(a, b, t) {
  return a.map((s, i) => s.dot
    ? { dot: s.dot.map((v, k) => lerp(v, b[i].dot[k], t)) }
    : { z: s.z, v: s.v.map((p, j) => p.map((v, k) => lerp(v, b[i].v[j][k], t))) });
}

// ------------------------------------------------------------------ corners
function corner(p, prev, next, cfg, keep, turn) {
  let ax = prev[0] - p[0], ay = prev[1] - p[1], bx = next[0] - p[0], by = next[1] - p[1];
  const d1 = Math.hypot(ax, ay), d2 = Math.hypot(bx, by);
  const flat = keep ? { a: p, c1: p, c2: p, b: p } : null;
  if (d1 < 1e-6 || d2 < 1e-6) return flat;
  ax /= d1; ay /= d1; bx /= d2; by /= d2;
  const theta = Math.acos(Math.max(-1, Math.min(1, ax * bx + ay * by)));
  if (theta < 0.02 || theta > Math.PI - 0.02) return flat;
  let r = p[2] * cfg.roundness;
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
  const tan = Math.tan(theta / 2), lim = Math.min(d1, d2) * (0.27 + 0.23 * open);
  const t = Math.min(r / tan, lim), rr = t * tan;
  const h0 = (4 / 3) * Math.tan((Math.PI - theta) / 4) * rr;
  const d = Math.min(t * (1 + 0.6 * cfg.smoothing), lim);
  const h = Math.min((d - t + 0.75 * h0) / 0.75, d), q = d - h;
  return {
    a: [p[0] + ax * d, p[1] + ay * d], c1: [p[0] + ax * q, p[1] + ay * q],
    c2: [p[0] + bx * q, p[1] + by * q], b: [p[0] + bx * d, p[1] + by * d],
  };
}

// Vertices with design radii -> path segments. `keep` emits every corner, so two poses share one command structure.
function segments(subs, cfg, keep, turn = 0) {
  const out = [];
  for (const s of subs) {
    let v = s.v, closed = !!s.z;
    if (s.dot) {
      const [x, y, r] = s.dot, q = r * (0.5 + (0.5 * cfg.stroke) / BASE);
      v = [[x - q, y - q, q], [x + q, y - q, q], [x + q, y + q, q], [x - q, y + q, q]]; closed = true;
    }
    const n = v.length, end = (p) => (p.length === 3 ? p : [p[4], p[5], 0]);
    const last = end(v[n - 1]);
    const closing = closed && Math.hypot(last[0] - v[0][0], last[1] - v[0][1]) > 1e-3;
    const at = (i) => {
      if (v[i].length !== 3) return null;
      const inc = i > 0 ? end(v[i - 1]) : closing ? last : null;
      const out = i < n - 1 ? (v[i + 1].length === 3 ? v[i + 1] : null) : closing ? v[0] : null;
      return inc && out ? corner(v[i], inc, out, cfg, keep, turn) : null;
    };
    const c0 = at(0);
    let pen = c0 ? c0.b : v[0];
    // Two corners that use up a whole edge leave a zero-length line between them; skip it.
    const line = (p) => { const still = Math.hypot(p[0] - pen[0], p[1] - pen[1]) < 1e-6; pen = p; if (keep || !still) out.push(["L", p]); };
    out.push(["M", pen]);
    for (let i = 1; i < n; i++) {
      const p = v[i];
      if (p.length === 6) { out.push(["C", [p[0], p[1]], [p[2], p[3]], [p[4], p[5]]]); pen = [p[4], p[5]]; continue; }
      const c = at(i);
      if (c) { line(c.a); out.push(["C", c.c1, c.c2, c.b]); pen = c.b; } else line(p);
    }
    if (c0) { line(c0.a); out.push(["C", c0.c1, c0.c2, c0.b]); }
    if (closed) out.push(["Z"]);
  }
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
export function pathData(subs, cfg, keep = false, m = ID, bends = null, turn = 0) {
  const P = (p) => `${n3(m[0] * p[0] + m[2] * p[1] + m[4])} ${n3(m[1] * p[0] + m[3] * p[1] + m[5])}`;
  let segs = segments(subs, cfg, keep, turn);
  if (bends && bends.length) segs = bend(segs, bends);
  return segs.map(([c, ...p]) => c + p.map(P).join(" ")).join("");
}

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
  const index = Object.fromEntries(icon.parts.map((p, i) => [p.id, i]));
  const state = icon.parts.map((p, i) => {
    const st = { m: ID, grow: 1, gone: false, o: p.hidden ? 0 : 1, trim: 1, trim0: 0, fill: null, w: 1 }, bends = []; let turn = 0;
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
    st.d = pathData(pose.geo[i], cfg, keep, st.m, bends, turn);
    return st;
  });
  const ops = [];
  icon.parts.forEach((p, i) => {
    const st = state[i], paint = p.accent ? "accent" : "color";
    const w = cfg.stroke * (p.thin ? cfg.detail : 1) * st.w * st.grow;
    const inside = p.clip || (!solid && (cfg.roundness > 1 || cfg.balance) && p.in);
    const clip = Array.isArray(p.clip) ? { d: rectPath(p.clip) } : inside ? { d: state[index[inside]].d, of: inside } : null;
    const base = { part: p.id, d: st.d, clip, erase: false, paint, alpha: st.o, t0: 0, t1: 1 };
    const stroke = (o) => {
      // trim0 ahead of trim is a gap that travels along the line: both ends of it are drawn.
      let t0 = st.trim0, t1 = st.trim;
      if (t0 > t1 + 1e-6) { if (t1 < 0.002) t1 = 1; else if (t0 > 0.998) t0 = 0; }
      ops.push({ ...base, mode: "stroke", w, t0, t1, ...o, alpha: Math.abs(t1 - t0) < 0.002 ? 0 : st.o });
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
const rectPath = ([x, y, w, h]) => `M${x} ${y}L${x + w} ${y}L${x + w} ${y + h}L${x} ${y + h}Z`;

// ------------------------------------------------------------------ SVG tree
export function strokeStyle(cfg) {
  const sharp = cfg.roundness < 0.15;
  return { cap: cfg.cap === "auto" ? (sharp ? "square" : "round") : cfg.cap, join: sharp ? "miter" : "round" };
}
const matrixText = (m) => (m.every((v, i) => Math.abs(v - ID[i]) < 1e-7) ? null : `matrix(${m.map((v) => Math.round(v * 1e5) / 1e5).join(" ")})`);

function opAttrs(op, cfg) {
  const color = op.erase ? "#000" : op.paint === "accent" ? cfg.accent || cfg.color : op.paint === "fill" ? cfg.fill || cfg.color : cfg.color;
  const a = { d: op.d };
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
const uidFor = (icon, cfg, extra) => `o${hash([icon.id, extra, cfg.variant, n3(cfg.stroke), n3(cfg.roundness), n3(cfg.balance), n3(cfg.gap)].join("|"))}`;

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
// Every track is one <g> with one CSS animation, so tracks compose instead of overwriting each other.
export function toAnimatedSVG(lib, icon, config = {}, { trigger = "loop", rest = 1100, label = null } = {}) {
  const cfg = { ...defaults, ...config }, uid = uidFor(icon, cfg, "a" + trigger);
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
  const prop = { x: (v) => `transform:translateX(${n3(v)}px)`, y: (v) => `transform:translateY(${n3(v)}px)`, rot: (v) => `transform:rotate(${n3(v)}deg)`, kx: (v) => `transform:skewX(${n3(v)}deg)`, ky: (v) => `transform:skewY(${n3(v)}deg)`, s: (v) => `transform:scale(${n3(v)})`, sx: (v) => `transform:scaleX(${n3(v)})`, sy: (v) => `transform:scaleY(${n3(v)})`, o: (v) => `opacity:${n3(v)}` };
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
    if (prop[t.k]) { css.push(frames(c, keys, prop[t.k])); rule(c, c, (t.at ? `transform-box:view-box;transform-origin:${t.at[0]}px ${t.at[1]}px;` : "") + (t.k === "o" && icon.parts.some((p) => t.p.includes(p.id) && p.hidden) ? "opacity:0;" : "")); }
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
  const smil = (p) => {
    const bent = bendsOf(p);
    if (bent.length) {
      const keys = sampled(bent.map(timeline));
      if (keys[keys.length - 1][0] < seqLen - 0.5) keys.push([seqLen, bent.map(() => 0), "l"]);
      const path = (v) => pathData(p.g || p.gs[0], cfg, true, ID, bent.map((t, i) => [t.k, v[i], t.at[0], t.at[1]]));
      const attrs = { attributeName: "d", dur, repeatCount: looped || icon.states ? "indefinite" : "1", keyTimes: keys.map((q) => n3(Math.min(1, q[0] / seqLen))).join(";"), values: keys.map((q) => path(q[1])).join(";") };
      if (trigger === "hover" && !icon.states) attrs.begin = `${uid}.mouseenter`;
      return { tag: "animate", attrs };
    }
    if (!p.gs) return null;
    const t = icon.tracks.find((q) => q.k === "d" && q.p.includes(p.id)) || { k: "d", w: [0, span, "io"] };
    const keys = timeline(t); keys.push([seqLen, 0, "l"]);
    return { tag: "animate", attrs: { attributeName: "d", dur, repeatCount: "indefinite", calcMode: "spline", keyTimes: keys.map((q) => n3(Math.min(1, q[0] / seqLen) * 1) || 0).join(";"), keySplines: keys.slice(1).map((q) => lib.eases[q[2]].map((v) => Math.max(0, Math.min(1, v))).join(" ")).join(";"), values: keys.map((q) => pathData(p.gs[q[1]], cfg, true)).join(";") } };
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
    if (cls.length === 1) node.attrs.class = cls[0];
    const anim = smil(p); if (anim) node.children = [anim];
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

// Omni Icons for the web. No dependencies, no build step.
//   <script type="module" src="…/web/omni-icons.js"></script>
//   <omni-icon name="bell" variant="duotone" stroke="1.75" accent="#ff5a36"></omni-icon>
import lib from "./icons.js";
import * as E from "./engine.js";

const byName = new Map();
for (const icon of lib.icons) {
  byName.set(icon.id, { icon, state: 0 });
  (icon.states || []).forEach((s, i) => byName.set(s, { icon, state: i }));
}

export const icons = lib.icons;
export const categories = lib.categories;
export const defaults = { ...E.defaults };
const mounted = new Set();

/** Change the defaults of every icon on the page. */
export function configure(config) { Object.assign(defaults, config); mounted.forEach((el) => el._refresh()); }

/** { icon, state } for an icon id ("play-pause") or a state name ("pause"); undefined if unknown. */
export const find = (name) => byName.get(name);

/** Best matches first: a whole word in the name, then the start of one, then search words. */
export function search(query) {
  const tokens = (s) => s.toLowerCase().split(/[^\p{L}\p{N}]+/u).filter(Boolean), words = tokens(query);
  if (!words.length) return lib.icons;
  return lib.icons.map((icon) => {
    const names = tokens([icon.id, icon.title, ...(icon.states || [])].join(" ")), tags = tokens(icon.tags.join(" ") + " " + icon.cat);
    let score = 0;
    for (const w of words) {
      if (names.includes(w)) score += names[0] === w ? 0 : 1;
      else if (names.some((n) => n.startsWith(w))) score += 2;
      else if (tags.includes(w)) score += 3;
      else if (tags.some((n) => n.startsWith(w))) score += 4;
      else return null;
    }
    if ([icon.id, ...(icon.states || [])].includes(words.join("-"))) score -= 1; // the exact name
    return { score, icon };
  }).filter(Boolean).sort((a, b) => a.score - b.score).map((r) => r.icon);
}

const need = (name) => { const f = byName.get(name); if (!f) throw new Error(`Omni Icons: no icon named "${name}"`); return f; };
export const toSVG = (name, config = {}, label) => { const f = need(name); return E.toSVG(f.icon, f.state, { ...defaults, ...config }, label); };
export const toAnimatedSVG = (name, config = {}, options) => E.toAnimatedSVG(lib, need(name).icon, { ...defaults, ...config }, { state: need(name).state, ...options });

const reduced = () => typeof matchMedia !== "undefined" && matchMedia("(prefers-reduced-motion: reduce)").matches;
const NS = "http://www.w3.org/2000/svg";
let serial = 0;

/** Draws one icon into a host element and animates it. The custom element and the React component both use this. */
export class OmniIconController {
  constructor(host) { this.host = host; this.uid = `omni${serial++}-`; this.state = 0; this.raf = 0; this.config = {}; }

  update(name, state, config) {
    const found = byName.get(name);
    if (!found) { this.stop(); this.icon = null; this.host.replaceChildren(); if (name) console.warn(`Omni Icons: no icon named "${name}"`); return; }
    const target = state !== null && state !== undefined && state !== ""
      ? Math.max(0, (found.icon.states || []).indexOf(state) >= 0 ? found.icon.states.indexOf(state) : Number(state) || 0) : found.state;
    this.config = config;
    if (this.icon !== found.icon) { this.stop(); this.icon = found.icon; this.state = target; this.pose = E.restPose(this.icon, target); this.mount(); return; }
    this.mount();
    if (target !== this.state) this.setState(target);
  }

  mount() {
    const cfg = { ...defaults, ...this.config }; this.cfg = cfg;
    const ops = E.resolve(this.icon, this.pose, cfg), st = E.strokeStyle(cfg);
    const svg = document.createElementNS(NS, "svg");
    const set = (el, attrs) => { for (const k in attrs) if (attrs[k] !== null && attrs[k] !== undefined) el.setAttribute(k, attrs[k]); };
    set(svg, { width: cfg.size, height: cfg.size, viewBox: "0 0 24 24", fill: "none", "stroke-linecap": st.cap, "stroke-linejoin": st.join, "aria-hidden": "true" });
    svg.style.cssText = "display:block;overflow:visible";
    this.refs = []; this.clips = [];
    const build = (node) => {
      const el = document.createElementNS(NS, node.tag); set(el, node.attrs);
      if (node.ref !== undefined) this.refs[node.ref] = { el, last: { ...node.attrs } };
      if (node.clipRef !== undefined) this.clips[node.clipRef] = el;
      (node.children || []).forEach((c) => el.appendChild(build(c)));
      return el;
    };
    E.buildTree(ops, cfg, this.uid).forEach((n) => svg.appendChild(build(n)));
    this.host.replaceChildren(svg); this.svg = svg; this.count = ops.length;
  }

  draw(pose) {
    this.pose = pose;
    const ops = E.resolve(this.icon, pose, this.cfg);
    if (ops.length !== this.count) return this.mount();
    ops.forEach((op, i) => {
      const ref = this.refs[i], next = E.opAttrs(op, this.cfg);
      if (!ref) return;
      for (const k in next) if (next[k] !== ref.last[k]) { if (next[k] === null) ref.el.removeAttribute(k); else ref.el.setAttribute(k, next[k]); }
      ref.last = next;
      if (this.clips[i]) this.clips[i].setAttribute("d", op.clip.d);
    });
  }

  run(duration, frame, done) {
    cancelAnimationFrame(this.raf); this.rate = 1; this.playing = true;
    let last = performance.now(), t = 0;
    const tick = (now) => {
      t += (now - last) * this.cfg.speed * this.rate; last = now;
      if (t >= duration) { this.playing = false; frame(duration); done && done(); return; }
      frame(t); this.raf = requestAnimationFrame(tick);
    };
    this.raf = requestAnimationFrame(tick);
  }

  /** Plays the gesture once, or moves a stateful icon without one to its next state. */
  play(done) {
    if (!this.icon) return;
    if (this.icon.states && !this.icon.solo) return this.setState((this.state + 1) % this.icon.states.length, done);
    if (this.playing || reduced()) return;
    this.run(this.icon.solo || this.icon.dur, (t) => this.draw(E.gesturePose(lib, this.icon, t, this.cfg.intensity, this.state)), done);
  }

  setState(next, done) {
    const i = typeof next === "string" ? this.icon.states.indexOf(next) : next;
    if (i < 0 || i === this.state) return;
    const from = this.pose, back = i < this.state && !(this.state === this.icon.states.length - 1 && i === 0 && this.icon.states.length > 2);
    this.state = i;
    this.host.dispatchEvent?.(new CustomEvent("omni-state", { detail: this.icon.states[i], bubbles: true }));
    if (reduced()) return this.draw(E.restPose(this.icon, i));
    this.run(this.icon.dur, (t) => this.draw(E.transitionPose(lib, this.icon, from, i, t, back, this.cfg.intensity)), done);
  }

  /** The pointer left: finish quickly rather than cutting the gesture off. */
  hurry() { this.rate = 2.2; }
  stop() { cancelAnimationFrame(this.raf); this.playing = false; }
}

const NUMERIC = ["size", "stroke", "detail", "roundness", "smoothing", "balance", "mono", "serif", "cut", "gap", "rotate", "speed", "intensity"];
const TEXT = ["variant", "cap", "color", "accent", "flip"];

if (typeof HTMLElement !== "undefined") {
  class OmniIconElement extends HTMLElement {
    static observedAttributes = ["name", "state", "trigger", "fill-color", "fill-opacity", "label", ...NUMERIC, ...TEXT];
    connectedCallback() {
      if (!this.style.display) this.style.display = "inline-block";
      this.style.lineHeight ||= "0";
      this._c ||= new OmniIconController(this); mounted.add(this); this._refresh(); this._bind();
    }
    disconnectedCallback() { mounted.delete(this); this._c?.stop(); this._off?.(); clearTimeout(this._loop); }
    attributeChangedCallback(k) { if (!this._c || !this.isConnected) return; this._refresh(); if (k === "trigger") this._bind(); }
    get config() {
      const c = {};
      NUMERIC.forEach((k) => { const v = this.getAttribute(k); if (v !== null && v !== "" && !Number.isNaN(+v)) c[k] = +v; });
      TEXT.forEach((k) => { const v = this.getAttribute(k); if (v) c[k] = v; });
      if (this.getAttribute("fill-color")) c.fill = this.getAttribute("fill-color");
      if (this.hasAttribute("fill-opacity")) c.fillOpacity = +this.getAttribute("fill-opacity");
      return c;
    }
    _refresh() {
      const label = this.getAttribute("label");
      if (label) { this.setAttribute("role", "img"); this.setAttribute("aria-label", label); } else this.setAttribute("aria-hidden", "true");
      this._c.update(this.getAttribute("name"), this.getAttribute("state"), this.config);
    }
    _bind() {
      this._off?.(); clearTimeout(this._loop);
      const trigger = this.getAttribute("trigger") || "hover", c = this._c;
      if (trigger === "appear") return void c.play();
      if (trigger === "loop") {
        const again = () => { this._loop = setTimeout(() => { c.play(); again(); }, (c.icon ? c.icon.dur / (c.cfg.speed || 1) : 0) + 1100); };
        c.play(); return again();
      }
      if (trigger !== "hover" && trigger !== "click") return;
      const target = this.closest("[data-omni-trigger],button,a,label,summary") || this;
      const on = (type, fn) => { target.addEventListener(type, fn); return () => target.removeEventListener(type, fn); };
      let dwell;
      // Stateful icons describe app state, so a pointer passing over must not flip them.
      const offs = trigger === "click" ? [on("click", () => c.play())] : [
        on("pointerenter", (e) => { if (e.pointerType === "touch" || (c.icon?.states && !c.icon.solo)) return; dwell = setTimeout(() => c.play(), 80); }),
        on("pointerleave", () => { clearTimeout(dwell); c.hurry(); }),
      ];
      this._off = () => { clearTimeout(dwell); offs.forEach((f) => f()); };
    }
    play() { this._c.play(); }
    setState(s) { this._c.setState(s); }
    get state() { return this._c?.icon?.states?.[this._c.state] ?? null; }
    set state(s) { this.setAttribute("state", s); } // React 19 assigns properties when they exist
  }
  if (!customElements.get("omni-icon")) customElements.define("omni-icon", OmniIconElement);
}

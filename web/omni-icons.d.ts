import type { OmniIconName } from "./names";
export type { OmniIconName } from "./names";

export interface OmniConfig {
  variant?: "outline" | "duotone" | "solid";
  size?: number;
  /** Stroke width on the 24 grid. Default 1.5. */
  stroke?: number;
  /** Weight of secondary strokes as a fraction of `stroke`. */
  detail?: number;
  /** 0 sharp, 1 as designed, 2 softest. */
  roundness?: number;
  /** 0 circular corners, 1 continuous corners. */
  smoothing?: number;
  /** 0 as drawn, 1 redrawn like a monospaced technical typeface. */
  mono?: number;
  /** 0 as drawn, 1 as if written with a broad nib: thick and thin strokes, flared ends, pointed corners. */
  serif?: number;
  /** 0 corners are round, 1 corners are cut off straight. */
  cut?: number;
  /** Corner symmetry, -1...1. 0 is even; the ends round one diagonal and sharpen the other. */
  balance?: number;
  cap?: "auto" | "round" | "square" | "butt";
  /** Clearance around overlapping parts. */
  gap?: number;
  color?: string;
  /** Color of the moving part. */
  accent?: string | null;
  /** Duotone fill color. */
  fill?: string | null;
  fillOpacity?: number;
  flip?: "none" | "horizontal" | "vertical" | "both";
  rotate?: number;
  speed?: number;
  /** 0 still, 1 as designed, 2 expressive. */
  intensity?: number;
}
export type OmniTrigger = "hover" | "click" | "loop" | "appear" | "none";
export interface OmniIconData { id: string; title: string; cat: string; tags: string[]; about: string; states?: string[]; dur: number }

export const icons: OmniIconData[];
export const categories: { id: string; title: string; group: string }[];
export const defaults: Required<OmniConfig>;
export function configure(config: OmniConfig): void;
export function find(name: string): { icon: OmniIconData; state: number } | undefined;
export function search(query: string): OmniIconData[];
export function toSVG(name: OmniIconName, config?: OmniConfig, label?: string): string;
export function toAnimatedSVG(name: OmniIconName, config?: OmniConfig, options?: { trigger?: "loop" | "hover"; rest?: number; label?: string }): string;

export interface OmniIconElement extends HTMLElement {
  play(): void;
  setState(state: string | number): void;
  get state(): string | null;
  set state(value: string | number);
}
declare global { interface HTMLElementTagNameMap { "omni-icon": OmniIconElement } }

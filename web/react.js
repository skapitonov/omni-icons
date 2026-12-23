// React 18+ wrapper: <OmniIcon name="play-pause" state={playing ? "pause" : "play"} variant="solid" />
import { createElement, forwardRef } from "react";
import "./omni-icons.js";

const kebab = (k) => k.replace(/[A-Z]/g, (c) => "-" + c.toLowerCase());

export const OmniIcon = forwardRef(function OmniIcon({ fill, className, style, ...props }, ref) {
  const attrs = { ref, class: className, style };
  if (fill) attrs["fill-color"] = fill;
  for (const k in props) if (props[k] !== undefined && props[k] !== null) attrs[k.startsWith("on") || k.startsWith("aria") || k === "children" ? k : kebab(k)] = props[k];
  return createElement("omni-icon", attrs);
});

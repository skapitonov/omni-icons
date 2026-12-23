import type { ForwardRefExoticComponent, HTMLAttributes, RefAttributes } from "react";
import type { OmniConfig, OmniIconElement, OmniIconName, OmniTrigger } from "./omni-icons";
export interface OmniIconProps extends OmniConfig, Omit<HTMLAttributes<HTMLElement>, "color"> {
  name: OmniIconName; state?: string; trigger?: OmniTrigger; label?: string;
}
export const OmniIcon: ForwardRefExoticComponent<OmniIconProps & RefAttributes<OmniIconElement>>;

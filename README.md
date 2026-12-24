# Omni Icons

1,033 icons you can reshape and that move for a reason. The bell swings from its crown and its clapper arrives late. Play splits into pause. The reel advances one hole at a time.

- **One drawing, any style.** Thickness, roundness, corner symmetry, fill, color and motion are settings, not separate files.
- **Two axes, like a variable font.** `serif` writes every icon with a broad nib: thick and thin strokes, flared ends, pointed corners, like the lettering on a fantasy map. `mono` runs from the drawing to a monospaced, technical version of it: circles become boxes, curves straight runs, line ends flat, and every icon fits one cell. `cut` slices the corners off. Any value in between works, and so does the motion.
- **Arrows go where they point.** A right arrow darts right and a down arrow drops. Only arrows that go in circles turn.
- **Animated like 2D animation.** Objects wind up, stretch, squash, bend and settle. Cloth trails, flames lick, lines rewrite themselves without disappearing. Every gesture works in outline, duotone and solid.
- **Morphs, not swaps.** 55 sets change between states point by point, and can reverse from any frame.
- **The same everywhere.** SwiftUI, UIKit, AppKit, plain HTML and React render from one source, and tests compare the two engines on every icon.

Interface, arrows, symbols, files, people, communication, security, time, shopping and text come first; then playback, music, cinema, concerts, design, animation, AI, business, development, devices, science, home, food, health, sports, weather, nature and travel.

## Use it

**SwiftUI:** add `https://github.com/skapitonov/omni-icons.git` in Xcode under File > Add Package Dependencies.

```swift
import OmniIcons

OmniIcon(isPlaying ? .pause : .play, size: 28, label: "Playback")
    .omniConfig { $0.variant = .duotone; $0.roundness = 1.4 }
```

**Web:** `npm install github:skapitonov/omni-icons`, or copy the `web` folder.

```html
<script type="module" src="/web/omni-icons.js"></script>
<omni-icon name="play-pause" state="play" variant="duotone" roundness="1.4"></omni-icon>
```

**Files:** `svg/` has every icon as outline, duotone, solid and animated SVG.

**Agents:** point them at [AGENTS.md](AGENTS.md).

## Browse it

Serve the folder (`python3 -m http.server`) and open `docs/`. It searches the library, applies any style and copies SVG.

## Add to it

[docs/AUTHORING.md](docs/AUTHORING.md) explains the icon format. Icons are text, about ten lines each.

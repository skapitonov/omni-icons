# Omni Icons: guide for coding agents

1,033 parametric, animated icons (1,105 glyphs, 55 morph sets) in 28 categories. One source, two renderers that draw the same thing: `web/` for browsers, `Sources/OmniIcons` for Apple platforms.

## Find an icon

Names are kebab-case on the web and camelCase in Swift (`play-pause`, `.playPause`). Do not guess names.

```bash
grep -hiE '^@.*(money|payment)' icons/*.omni     # id, title and search tags
grep -A3 '^@bell ' icons/01-interface.omni       # what it is and how it moves
```

Variants follow one pattern: `document-add`, `folder-lock`, `mail-check`, `user-x`, `cloud-alert`. The endings are `add`, `remove`, `check`, `x`, `alert`, `search`, `lock`, `heart`, `star`, `download` and `upload`, on document, folder, clipboard, image, bookmark, mail, comment, bell, phone-call, calendar, shield, cloud, database, server, package, cart, bag, user, location and book. Not every pair exists, so check.

In code: `search("money")` on the web, `OmniLibrary.shared.search("money")` in Swift, best match first. Both list `id`, `title`, `tags`, `about` and `states`.

## SwiftUI (iOS 17, macOS 14, tvOS 17, watchOS 10, visionOS 1)

```swift
.package(url: "https://github.com/skapitonov/omni-icons.git", branch: "main")   // product: OmniIcons
```

```swift
import OmniIcons

OmniIcon(.bell)                                        // decorative, plays on hover
OmniIcon(.bell, size: 20, label: "Notifications")      // spoken by VoiceOver
OmniIcon(isPlaying ? .pause : .play, label: "Playback") // morphs when isPlaying changes
OmniIcon(.cart, trigger: .none, playOn: itemCount)     // performs once per change

extension OmniConfig {
    static let house = OmniConfig { $0.variant = .duotone; $0.stroke = 1.75; $0.accent = OmniColor(hex: "#ff5a36") }
}
RootView().omniConfig(.house)                          // styles every icon below
```

Color follows `.foregroundStyle`. Triggers: `.hover` (default), `.tap`, `.appear`, `.loop`, `.none`. On iOS there is no hover, so use `playOn`, `.tap` or `.appear`.

UIKit: `OmniIconView(.play)`, then set `name = .pause` to morph or call `play()`. For bar items, `UIImage.omni(.bell)`. AppKit: `NSImage.omni(.bell)`.

## Web

```bash
npm install github:skapitonov/omni-icons     # or copy the web/ folder; it has no dependencies
```

```html
<script type="module">import { configure } from "omni-icons"; configure({ variant: "duotone", stroke: 1.75 });</script>

<button><omni-icon name="bell" label="Notifications"></omni-icon></button>
<omni-icon id="p" name="play-pause" state="play" size="32" accent="#ff5a36"></omni-icon>
<script type="module">p.setState("pause"); // morphs. For gestures: element.play()</script>
```

React: `import { OmniIcon } from "omni-icons/react"`, then `<OmniIcon name="play-pause" state={playing ? "pause" : "play"} />`.

Color follows CSS `color`. Triggers: `hover` (default, from the nearest button or link), `click`, `appear`, `loop`, `none`.

## Anywhere else

`svg/outline`, `svg/duotone`, `svg/solid` and `svg/animated` hold ready files in the default style. For other styles call `toSVG(name, config)` or `toAnimatedSVG(name, config)` on the web, or `OmniSVG.string`, `.animated` and `.flattened` in Swift. Flattened is one filled path, which is what Android VectorDrawable and icon fonts need.

## Settings

Same names everywhere. On the web attribute form, `fill` is `fill-color` and `fillOpacity` is `fill-opacity`.

| Setting | Range | Default | |
|---|---|---|---|
| `variant` | outline, duotone, solid | outline | |
| `stroke` | 0.5 to 3 | 1.5 | on the 24 grid |
| `detail` | 0.4 to 1 | 1 | weight of fine lines |
| `roundness` | 0 to 2 | 1 | 0 sharp, 1 as drawn |
| `smoothing` | 0 to 1 | 0.6 | circular to continuous corners |
| `balance` | -1 to 1 | 0 | corner symmetry; the ends make leaf shapes |
| `mono` | 0 to 1 | 0 | an axis: 0 as drawn, 1 redrawn like a monospaced technical typeface. Every value between is a valid style |
| `serif` | 0 to 1 | 0 | the other axis: written with a broad nib, with thick and thin strokes, flared ends and pointed corners. A fantasy, storybook look |
| `cut` | 0 to 1 | 0 | round corners to corners cut off straight |
| `cap` | auto, round, square, butt | auto | |
| `gap` | 0 to 2.5 | 1.25 | clearance between overlapping parts |
| `color`, `accent`, `fill` | color | inherit | whole icon, moving part, duotone fill |
| `fillOpacity` | 0 to 1 | 0.16 | |
| `flip`, `rotate` | none/horizontal/vertical/both, degrees | none, 0 | |
| `speed`, `intensity` | 0.25 to 2, 0 to 2 | 1, 1 | |

## Rules

1. Set one style at the root. Do not restyle single icons.
2. For icons with states, change the state. Never cross-fade two icons or toggle visibility.
3. State shows what the app is doing, so stateful icons ignore hover. Drive them from your data. Arrows, chevrons and carets are the exception: they are sets too, but on hover or `play()` they move the way they point and turn only when you change the state.
4. Motion plays once per event, about 0.9 s. Loop only for real progress. For icons people pass over all day, lower `intensity` to 0.5 or raise `speed` to 1.4.
5. Do not wrap icons in your own animation. Reduced motion is already handled.
6. Label icons that stand alone. Leave the label out beside visible text.
7. Do not edit generated files: `web/icons.js`, `web/names.d.ts`, `Sources/OmniIcons/Resources`, `OmniIconName+Generated.swift`, `svg/`.

New icons: see [docs/AUTHORING.md](docs/AUTHORING.md). If you change `web/engine.js`, make the same change in `Sources/OmniIcons/Engine.swift`; `swift test` compares them on every icon.

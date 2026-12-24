# Drawing an icon

Icons live in `icons/*.omni`, one file per category. The first line is `# id | Title | Group`, and the group is Essentials, Creative, Work or World. Add or edit a block, then:

```bash
python3 tools/build.py          # validates, then writes the JSON, JS and Swift names
swift build && .build/debug/omni strip --out strip.png my-icon   # look at every frame
swift build && .build/debug/omni sheet --out sheet.png my-icon   # outline, duotone, solid; add --mono 1 --cut 1 or --serif 1
swift test                      # engines agree, gestures land on rest, drawings have no stray marks
.build/debug/omni svg --out svg # refresh the static files
```

Look at the strip before you call an icon finished. Try `--round 0`, `--round 2` and `--stroke 2.75` too.

## A block

```
@bell Bell | notification alert reminder ring
: The dome swings from its crown and the clapper arrives a beat late.
dome body M4.5 16.75 C5.6 15.4 6 13.8 6 11.6 V9.75 A6 0 1 18 9.75 V11.6 C18 13.8 18.4 15.4 19.5 16.75 Z
clapper line+accent M9.75 19.75 C10.2 20.7 11 21.25 12 21.25 C13 21.25 13.8 20.7 14.25 19.75
> dome rot@12,3.5 0:0 140:13:s 340:-10:s 540:6:s 740:-3:s 900:0:s
> clapper rot@12,3.5 0:0 60:0 220:17:s 430:-13:s 640:8:s 840:-4:s 1000:0:s
```

| Line | Meaning |
|---|---|
| `@id Title \| tags` | Name and search words |
| `: sentence` | What the motion means. If you cannot write it, there is no gesture yet |
| `id role+flags path` | A part, painted in order |
| `= a b c` | State names. Makes the icon a morph set |
| `> parts property keys` | Motion |

## Roles

| Role | Outline | Duotone | Solid |
|---|---|---|---|
| `body` | stroke | stroke and tint | filled |
| `line` | stroke | stroke | stroke |
| `detail` | stroke | stroke | cut out |
| `dot`, `fill` | filled | filled | filled |
| `pip`, `glyph` | filled | filled | cut out |
| `tint` | none | tint | none |

`dot` and `pip` take only `O x y r`; they grow with stroke width and turn square at roundness 0.

Flags: `accent` (the part that moves; every icon has one), `halo` (covers what is behind the part, with a clear gap around strokes and in solid), `hidden` (invisible at rest, for sparks and ripples), `thin` (follows the detail weight), `clip:partId` or `clip:x,y,w,h`.

## Paths

24-unit grid, live area 1.4 to 22.6. SVG letters `M L H V C Q Z`, absolute or relative, plus:

| | |
|---|---|
| `x y~r` | corner radius at this point (0.5 if omitted, `~0` stays sharp). Only between straight lines |
| `A r large sweep x y` | circular arc |
| `G cx cy r a0 a1` | arc by clock angle: 0 is up, 90 is right |
| `O cx cy r`, `E cx cy rx ry`, `R x y w h r` | circle, ellipse, rounded rectangle |
| `N cx cy r n rot cr`, `S cx cy R r n cr` | polygon, star |
| `K cx cy R`, `J cx cy R r n cr` | sparkle, gear |
| `;` | ends a subpath |

Never bake rounding into curves when a corner will do: `~r` corners follow the roundness, smoothing and symmetry settings, curves do not.

## Motion

Write motion with verbs first, and add raw keyframes for what only this object does. A good gesture has three layers: the main action, a reaction in what it touches, and something loose that follows late.

### Verbs

```
* dome swing 13 5 @12,3.5        // amplitude 13°, 5 beats, hinged at the crown
* clapper follow dome 60 1.3     // the same motion, 60 ms late and 1.3 times as large
* a,b,c hop:90 2.6 @b            // each part starts 90 ms after the one before
* box thud .07 @b +540           // squash when something lands on it at 540 ms
```

| Verb | What it does |
|---|---|
| `hop h` | crouches, jumps, lands, squashes. Anchor it to the ground, `@b` |
| `pop a` | dips, bursts past full size, wobbles |
| `thud a` | takes a hit and recovers |
| `swing a n`, `swingx`, `swingy` | a push that decays over `n` beats |
| `lean a` | rocks over a planted base |
| `whip a n`, `flap a n` | bends sideways or up and down, then decays |
| `nudge dx,dy` | winds up, goes, holds, comes back |
| `fly dx,dy` | leaves along its direction and arrives from behind |
| `press dy` | is pushed in and springs back |
| `spin deg` | winds back, turns, seats. For shapes that match themselves after the turn |
| `tilt a`, `open a` | tips and returns; opens on a hinge and falls shut |
| `draw lead pen` | rewrites a line. An eraser runs just ahead of the pen, so the line is never gone |
| `pulse a dim` | passes a signal on. Stagger it outward from the source |
| `emit a` | for hidden parts: thrown out, then gone |
| `beat a`, `breathe a`, `bob h n`, `rattle a n`, `blink`, `blink2`, `glow` | what they say |
| `refillx low`, `refilly low` | drains, then fills with a slosh |
| `follow part lag gain` | repeats another part's motion, late |

After the numbers: `@anchor`, `+delay` in ms, `x1.3` to slow it down. Anchors are `@x,y`, or the edges of the listed parts: `@c @t @b @l @r @tl @tr @bl @br`. `@b:part` uses another part's edge. They work in raw keyframes too.

### Keyframes

Properties: `x y rot kx ky bx by s sx sy o trim trim0 fill w`. All but `x y` and the last five need an origin: `rot@12,4`. A key is `ms:value:ease`, and the ease shapes the arrival at that key.

`kx ky` skew, in degrees. `bx by` bend: the root holds and points move with the square of their distance from it, by the given amount at 10 units. Use bends for anything soft: cloth, flames, leaves, cables, stems.

Eases: `io` on-screen move, `s` swing, `o` arrival, `i` departure, `r` rise to an apex, `f` fall from one, `c` contact, `b` seats with overshoot, `q` driven turn, `p` pen stroke, `l` linear, `h` hold then jump.

The first `x` or `y` line of a part is outermost, so put travel before squash. Full turns (`rot!`) always happen inside everything else.

A visible part may still start from nothing (`o 0:0 …`, `trim 0:0 …`). The build then makes it leave first, right before it enters, so nothing blinks away.

Add `!` (`rot!@12,12`) when the amount must not scale with intensity, such as a full turn.

The tests watch every icon at 60 frames a second, in all three styles and at sharp, soft and uneven corners. They fail if a part blinks or jumps, if the icon leaves its canvas, or if it barely moves.

The build refuses a gesture that does not end at rest, and warns when two icons share the same choreography. The motion should be something only this object could do.

## The mono master

Every icon has a second drawing, which `mono` blends towards. `tools/mono.py` makes it at build time: arcs and curves become straight runs that meet in a knee, corners tighten, ends that touch a curve follow it, and the icon is squeezed towards a shared cell. You rarely need to do anything. Look at `omni sheet --mono 1 --cut 0` and `--cut 1`, and step in only where it is clumsy:

```
~ moon 19.9,13.6 14.4,21.25~2.2>11,21.25 2.75,21.25~3.4>2.75,13
~ cell 0.96 1
```

`~ part` takes one entry for each point of the part's path, in order: `x,y~r` for a corner, `knee~r>end` for a curve, with `+` between knees when a curve needs several. A path shorthand such as `O` or `G` is one curve per quarter, cut at the compass points. In a morph set, `~ part/1` is the drawing of the second state. `~ cell x y` sets the squeeze by hand, for icons whose parts would otherwise get too close.

A shape that spins by less than a quarter turn will not land on itself once it is boxed. Give such a gesture a turn of 90, 180 or 360 degrees.

## The serif axis

`serif` needs no second drawing: the engines write the same lines with a slanted nib. The build only works out how large a serif each line end has room for, and which shapes must keep straight sides because something runs along them. Check `omni sheet --serif 1` for ends that crowd each other.

## Morph sets

Give one path per state, separated by `||`, with the same number of points in the same order. Values per state are separated by `|`, followed by the time window:

```
@menu-close Menu / Close | hamburger navigation x
: The outer bars cross as the middle one lets go.
= menu close
top line+accent M3.75 6.25 H20.25 || M6 6 L18 18
mid line M3.75 12 H20.25
bot line+accent M3.75 17.75 H20.25 || M6 18 L18 6
> top,bot d 0-340:io
> mid sx@12,12 1|0 0-180:o
```

A verb or keyframes on a morph set add a flourish that plays on every change, such as `* top,bot pop .1 @12,12`.

Sets that differ only by quarter turns, such as arrows, can also have a gesture of their own. Write it with `>>` and `**`, for the first state. It is turned to fit the others, plays on hover and `play()`, and leaves the state alone:

```
= arrow-right arrow-down arrow-left arrow-up
> shaft,head rot@12,12 0|90|180|270 0-340:b
>> head x 0:0 130:-2.2:io 300:1.7:o 600:-0.4:io 740:0:s
```

An arrow moves the way it points. It never tilts or drifts sideways, and a test checks that; only arrows that go in circles turn.

`d` sets when the geometry changes. Going back plays the windows in reverse, and a change can start from any frame.

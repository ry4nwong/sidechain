# Add a fixture profile

A fixture profile tells Sidechain what each DMX channel of a light means. Sidechain computes the
values; the profile only maps them. **No Swift required.**

## 1. Find the channel table

Open the official manual of your light and find the table for the DMX mode you use
(e.g. "8 CH mode"). Note the page number: you'll cite it.

## 2. Copy the template

```sh
cp Profiles/community.generic.par-rgbw-6ch.json Profiles/acme.spot-rgb-7ch.json
```

## 3. Describe every channel, in order

| `kind` | Meaning |
|---|---|
| `dimmer` | Master dimmer of the fixture |
| `red`, `green`, `blue`, `amber` | Color emitters |
| `white` | White LED mixed with the color |
| `blinder` | Independent white/COB element (blinders, warm white strips) |
| `constant` | Fixed value from `value` (e.g. shutter open = 255) |
| `ignore` | Sent as 0: strobe, macros, programs, sound mode, UV (no UV colour yet)… |
| `control` | Lasers only, see [3c](#3c-lasers-control-channels): sent from the laser look, or `value` without one |

Rules:

- The number of entries **must equal** the channel count of the mode.
- Strobe, macro, program and sound-to-light channels are always `ignore`. Sidechain never
  triggers internal programs. The one exception in this fork is a laser, whose pattern, zoom,
  rotation and colour channels are `control` channels (3c).
- Pixel fixtures: repeat `red/green/blue` per segment, in physical order. Use `"segment": n`
  only if the manual interleaves channels unusually.

```json
{
  "id": "acme.spot-rgb-7ch",
  "name": "Spot RGB",
  "manufacturer": "Acme",
  "mode": "7 CH",
  "isGeneric": false,
  "isVerified": false,
  "notes": "Manual v2.1, p.12. https://example.com/manual.pdf",
  "channels": [ { "kind": "dimmer", "value": 0 }, … ]
}
```

Set `"isVerified": true` **only** if you tested the profile on the physical light.

## 3b. Optional: how the preview draws it

The stage preview draws each light from its profile. By default Sidechain infers the shape from
the channels: several repeated `red/green/blue` groups are a **bar** with its zones left to
right in channel order, a single colour group is a **PAR**, white/blinder channels alone are a
**blinder**. When that is not what your light looks like, add an optional `visual` key:

```json
"visual": { "kind": "bar", "zones": "horizontal" }
```

| Key | Values |
|---|---|
| `kind` | `triangle`, `par`, `bar`, `wash`, `spot`, `movingHead`, `strip`, `arch`, `blinder`, `laser`, `generic` |
| `zones` | Optional order of the RGB zones: `horizontal` (left → right), `vertical` (top → bottom), `radial` (around the centre, clockwise from the top), `grid` |
| `columns` | Only with `"zones": "grid"`: zones per row (1 or more) |

The preview then draws a PAR as a round can with its LED array, a bar or strip as a row of pixels, a
`wash` as an LED panel, a `spot` or `movingHead` as a head on its yoke and a `blinder` as round COB
cells, each zone and white emitter coloured from the DMX values. A `laser` is a small housing with
its aperture. An `arch` is a rope or strip run up one side of a wall or doorway, across the top and
down the other side: a glowing tube in one colour, as wide as it is high and as high as the stage
allows (`Profiles/community.generic.rope-arch-rgb-3ch.json`;
the same rope laid straight is a `strip`).

`visual` only changes the drawing: it never changes a DMX value, and it is not part of the
patch fingerprint, so adding it never un-confirms a patch. `CommunityProfilesTests` checks it.

## 3c. Lasers: control channels

A laser has no red, green and blue to mix. Its channels choose a pattern, a size, a rotation, a
colour from a list. Describe every such channel as `control`:

```json
{ "kind": "control", "value": 225, "name": "Layer A on/off", "gate": true,
  "ranges": [
    { "from": 0, "to": 0, "label": "Off" },
    { "from": 200, "to": 254, "label": "Manual" }
  ] }
```

| Key | Meaning |
|---|---|
| `value` | The default byte: sent whenever no laser look sets the channel. Choose defaults that give a still, visible pattern and never an automatic or sound program |
| `name` | Optional. What the channel does ("Rotation"), shown in the laser bench |
| `ranges` | Optional. What each span of values does (`from`, `to`, `label`), shown next to the bench slider. Labels only |
| `gate` | Optional. `true` on the channels that switch the output on and off. A gate channel is sent as 0 whenever the laser is dark: master or group at 0, stop, a look that is not lit. Blackout zeroes every channel, as for any light |

A laser look (`LaserLook`) sets each control channel to a fixed value, a list of values stepped on
the beat, a range that follows the Energy, or the colour nearest to the scene's. Control channels
are never dimmed: only the gate follows the light level.

Add an optional `laser` key so Sidechain knows which channel is which. It is used to follow the scene's
colour and to draw a stand-in on the stage; it never changes a DMX value by itself.

```json
"visual": { "kind": "laser" },
"laser": {
  "layers": [
    { "power": 1, "group": 3, "pattern": 4, "zoom": 5, "rotation": 6, "moveX": 7, "moveY": 8, "color": 12 }
  ],
  "colors": [
    { "value": 8, "name": "Red", "r": 1, "g": 0, "b": 0 }
  ]
}
```

| Key | Meaning |
|---|---|
| `layers` | One entry per independent pattern layer. Channel numbers count from 1. `power` and `pattern` are required; `group`, `zoom`, `rotation`, `moveX`, `moveY`, `color` are optional |
| `colors` | The fixed colours of the colour channel: the first `value` that selects each one, its `name` and its RGB (0…1) |

The stand-in reads zoom, rotation and move channels the way the Ehaho L2600 manual defines them:
0–127 is a static value, 128–255 is animated in four bands of 32 values, faster towards the top
of each band. A laser with other conventions still works; only its stand-in will be off.

Like `visual`, `laser` is not part of the patch fingerprint. The channel entries are, labels included:
editing a `name`, a range, a `value` or a `gate` un-confirms a patch that uses the profile.
`Profiles/ehaho.l2600-34ch.json` is a complete example. Lasers can blind: say the laser class in
`notes`, and never aim one at people.

## 4. Test it

```sh
swift test --filter CommunityProfilesTests
```

The test checks JSON validity, unique ids, channel sanity and the `visual` key. Then try it in the app:
**Configurazione → Luci**, pick your profile, use the red/white 5-second test.

## 5. Open a PR

Title: `fixture: Acme Spot RGB (7 CH)`. Include the manual link and whether you
tested it on hardware. Thank you!

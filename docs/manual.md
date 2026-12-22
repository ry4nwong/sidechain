# RAYS user guide

RAYS plays lighting choreographies on real DMX fixtures, in time with the music. It takes the tempo
and the downbeat from Ableton Link, Pioneer Pro DJ Link or MIDI Clock, and sends DMX over Art-Net,
sACN or a USB DMX interface. This guide takes you from a fresh install to a show.

- [Install](#install)
- [First launch without lights](#first-launch-without-lights)
- [Connect your DMX output](#connect-your-dmx-output)
- [Patch your lights](#patch-your-lights)
- [Choose the beat source](#choose-the-beat-source)
- [Play a show](#play-a-show)
- [Arrange the Live window](#arrange-the-live-window)
- [Edit scenes](#edit-scenes)
- [Controllers](#controllers)
- [Keyboard shortcuts](#keyboard-shortcuts)
- [Where your data lives](#where-your-data-lives)
- [Troubleshooting](#troubleshooting)

## Install

Download `RAYS-<version>-macOS-arm64.zip` from the
[latest release](https://github.com/gasparoff/rays/releases/latest), unzip it and move **RAYS.app** to
Applications. RAYS needs macOS 14 or later on Apple silicon.

From 0.2.0 releases are signed with a Developer ID and notarized by Apple: RAYS opens with a double
click, and Pro DJ Link is built in, with nothing else to install. With 0.1.0, which is not notarized,
macOS says it can't check the app: open System Settings → Privacy & Security once and click
**Open Anyway**. You can check any download against its SHA-256 file and build attestation, as
described in [SECURITY.md](../SECURITY.md).

The first time RAYS looks for lights or consoles, macOS asks for permission to use the **local network**.
Allow it: Art-Net, sACN, Pro DJ Link and Ableton Link all need it.

To build from source instead, see the [Quick start](../README.md#quick-start).

## First launch without lights

RAYS opens on the **Live** window with the output off and the show stopped: the last scene is
selected but nothing moves until you press **Play** in the top bar (or a scene pad). The same button then
becomes **Pause**: it fades to dark and keeps the scene for the next Play. The stage preview draws your lights from the
exact DMX values RAYS would send, so everything in this guide works without any hardware: you can
learn the app and design scenes on a laptop.

A fresh install of this fork starts with one light on the stage, the laser (Ehaho L2600, 34-channel
mode, address 1), the **Open DMX cable** as the output and **Listen** as the beat source. Because of
Listen, macOS asks at once for permission to capture audio; if you refuse, RAYS runs on its internal
tempo and the status reads **Listen · no signal**. The laser's patch is saved but not confirmed: nothing
is sent to it until you tick **I've set the mode and address on each light to match this list** in
*Setup › Lights* and turn the lights on. Everything can be changed in Setup, and RAYS keeps what you choose.

The status at the top tells you what the output is doing:

| Status | Meaning |
|---|---|
| **Output off · preview only** | Nothing goes on the wire. The preview still plays. |
| **Output on** | DMX is sent to the interface chosen in Setup. |
| **BLACKOUT** | Every channel is at zero, whatever the scene. |

**Lights on** (or Space) turns the output on; **Lights off** turns it off. RAYS remembers the choice for
the next launch. Editing the patch or switching to another interface turns the output off, so a change
in Setup never lights up a stage by surprise.

## Connect your DMX output

Open **Setup → Network** and pick a **Protocol**:

- **Art-Net** for an ENTTEC ODE MK3 or any Art-Net node. RAYS discovers nodes on the network
  and lists them under *ENTTEC nodes found*; choose yours with **Use this one**, or **Use manual IP** if
  discovery is blocked. **Web page** opens the node's own configuration page.
- **sACN (E1.31)** for receivers that speak it, in **Multicast** or **Unicast**. Choose how Art-Net
  universe numbers map to sACN (Art-Net 0 → sACN 1, or the same number).
- **DMX USB Pro** for ENTTEC DMX USB Pro and compatible widgets (DMXking ultraDMX Pro/Micro).
- **Open DMX cable** (default) for FTDI cables without a processor (ENTTEC Open DMX USB, DSD TECH
  SH-RS09B).
  Experimental and not yet tested on hardware: [docs/hardware.md](hardware.md#dmx-outputs) says what
  to expect, and when the DMX line is silent.

Changing protocol turns the output off. Turn it back on when you're ready.

**Mac straight to the node with a cable, no router?** Choose the Ethernet **Adapter**. If the node sits
on 192.168.0.x, RAYS can add the single address 192.168.0.20/24 to that adapter; macOS asks for an
administrator password. DHCP, Wi-Fi, DNS and the gateway are left alone, and **Remove the lights
address** takes it away again. With a switch or a router you don't need this.

## Patch your lights

Open **Setup → Lights**. The patch is the list of your fixtures: for each one a **Profile** (brand,
model and DMX mode), a DMX **Address** and an Art-Net **Universe**.

1. Press **Add light**: in the form that opens, pick each fixture's **Profile** (around 320 modes from 112 lights are built in),
   its universe and address, and **Add** it. **Quick presets** fill the reference Varytec rig in one click,
   with the line to copy onto each light, such as *Mode → DMX, CH Mode → 08CH, Address → 008*.
2. Set the address exactly as it is on the fixture's display, and set the fixture to the same DMX mode
   (channel count) as the profile. The editor refuses fixtures whose channels overlap in a universe.
3. **Quick test · 5 seconds**: **Solid red** or **Warm white** confirms the address and the mode on the
   real light. Tests never clear a blackout.
4. Tick **I've set the mode and address on each light to match this list** and **Save**. DMX is one-way:
   the app cannot see the lights, so it sends nothing until you say the real ones match. Any later
   change clears the tick, so a patch that wasn't checked on the lights is never sent.

Your light is missing? A profile is one JSON file: see [Add a fixture](adding-a-fixture.md). You can
also build one in the app with **Create profile**, choosing what each channel does. Fixtures' internal
strobe, macro, program and sound-to-light channels are never driven by RAYS.

RAYS lays the rig out on three positions today (left, center, right) and every scene is written for
them. Support for any number of groups placed freely on the stage is being built
([ADR 0005](adr/0005-flexible-rig-model.md)).

## Choose the beat source

Open **Setup → Controller** and choose the **Beat source**:

- **Automatic**: RAYS joins the **Ableton Link** session (Traktor, rekordbox, djay,
  Ableton Live, Serato and many more) and, if it finds Pioneer CDJ/XDJ consoles on the network, follows
  the master deck over Pro DJ Link through the bundled Beat Link helper. **Auto master** follows
  whichever deck is master; you can pin **Deck 1** or **Deck 2** instead.
- **Link only**: Ableton Link without the console connection.
- **Console**: Pro DJ Link only.
- **MIDI Clock** (experimental): RAYS listens to MIDI Clock on every MIDI input; Start marks the first
  beat of the bar.
- **Listen** (default): RAYS follows the music this Mac plays. See below.
- **rekordbox** (experimental): while rekordbox 7.2.18 runs on the same Mac (Apple silicon), RAYS takes
  the tempo, the beat and beat 1 of the bar from rekordbox's master deck, without listening. It also
  knows which bars of the track are Breakdown, Build and Drop, from the bass in each bar, so **Auto**
  changes scene exactly on the bar. rekordbox has to be re-signed once, which changes your copy of it:
  read [The rekordbox beat source](rekordbox.md) first.

With no source at all, the internal clock runs. Set it with **TAP**, the arrows next to the BPM, or by
typing a value.

Tempo shows at the top of the Live window, with four beat marks. If the lights hit on the wrong beat of
the bar, press **R** (or ↺) on the downbeat: the running scene restarts from its first beat. Ableton Link's
tempo and phase are not changed.

**Listen** is for DJ software that cannot send its tempo, such as rekordbox with a controller. RAYS hears
what the Mac plays to one audio output (no microphone, no cable; macOS asks once for permission to
capture audio), finds the tempo and the beats in the music, and keeps the lights and the laser looks on
them, also while you move the tempo fader. To set it up:

1. Choose **Listen** (a fresh install starts on it), then the audio output the music goes to. With a DJ
   controller, pick the controller and channels **1–2** (the master output; 3–4 is usually the headphone
   cue). The meter moves when RAYS hears the music.
2. Play a track. After a few seconds the status shows the tempo and **Locked**; at the top of the Live
   window it reads **Listen · 140.0 BPM**.
3. RAYS hears the beats but not where a bar starts: press **R** on the "one".
4. **Light timing** moves the lights against the beat, up to 150 ms each way. If they hit
   after the beat you hear, move it left; if they hit before it, move it right.
5. **Energy boost** lets loud music push Energy up on top of your fader: nothing in a breakdown,
   the amount you set in a drop (it follows the same two thresholds as Auto, below). The fader stays
   where you put it. **Off** switches it off.
6. **Hold still when the music stops** is on from the start. When you cut the music, pull the fader down
   or a track ends, the lights ease within a third of a second to a dim, still glow in the color of the
   scene, and the laser goes dark, instead of flashing on with no sound. They are back the moment the
   music is. The stage then reads **No sound · lights hold still**. Turn the switch off to try scenes
   without music; it is always off while the scene editor is open. Very short gaps inside a sparse
   track can dim the lights for an instant.

What to expect: in a breakdown without drums the lights keep running at the last tempo
and lock again when the beat returns; the status reads **Listen · searching** while there is sound without
a steady beat and **Listen · no signal** in silence. After a jump in tempo, such as a cut to a track at
another speed, RAYS needs about 4–5 seconds. While you ride the tempo fader the lights trail the beat a
little and settle a few seconds after you stop. The tempo is looked for between 100 and 190 BPM, so slower
or faster music reads as a multiple (85 BPM as 170). Half-time dubstep at 140 reads as 140.

**Auto** lets the music pick the scene as well. It needs Listen, or rekordbox, which finds the parts in
its own way, without the meter and the thresholds described here: see
[The rekordbox beat source](rekordbox.md). With Listen, RAYS reads three parts of a track from
how loud the music really is: **Breakdown**, **Build** and **Drop**. Each one starts a pad of the bank
selected in the Live window. In the EDM bank those are its three scenes of the same names; in the House
bank they are Amber, Pulse and Drop. Choose other pads in *Setup › Controller*, below the Listen settings
(**Breakdown plays**, **Build plays**, **Drop plays**).

- Turn it on with **AUTO** in the top bar of the Live window (or the switch in Setup, or a controller
  button assigned to *Auto scenes* with Learn). The button shows the part it reads.
- The meter in Setup shows the true loudness of what plays, on a fixed scale: **100 %** is the loudest a
  track can be (0 dB), **0 %** is 30 dB below that. It is not compared with the rest of the track, so a
  threshold means the same in every track.
- Two thresholds are markers on the meter, and the meter is their slider: drag a marker to move it. Their
  positions are written under it. **Build starts at** begins at 63 % (−11 dB) and **Drop starts at** at
  80 % (−6 dB). Move them so the breakdowns of your music sit left of the first marker and the
  drops right of the second. How loud the music arrives depends on the trim and master of your DJ
  software: if it never reaches a marker, move the marker left. It works with Auto off, so you can watch
  a track first.
- A drop also needs bass. The **Bass** light next to the meter is lit while a kick or a bass line carries
  the music. Music as loud as a drop without bass counts as a build, so killing the bass in a drop goes
  to Build in a little under a second, and bringing it back returns to Drop at once. A build that is as
  loud as a drop and has bass counts as a drop.
- A drop starts at once. Leaving a drop takes one beat. Every other change waits until the new part has
  lasted two beats, and at least eight beats after the previous change, so the lights do not flicker
  between scenes.
- A locked beat is not needed: Auto follows whenever Listen hears music. In silence it leaves the scene
  as it is, and the line next to the meter reads **Still · no sound** (see *Hold still when the music
  stops* above).
- Pressing a scene pad, a personal scene, Stop or Build → Drop turns Auto off and you are in charge.
  Press **AUTO** to hand the choice back. Blackout, Pause and the faders leave it on.

## Play a show

The Live window holds everything you touch during a set.

**Scenes.** The House bank has six scenes, on keys **1–6**. The EDM bank has four, on keys **1–4**:

| Key | House bank | EDM bank |
|---|---|---|
| 1 | Amber · warm breath | Breakdown · a slow glow, no hits |
| 2 | Sunset · offbeat groove | Build · a 16-beat loop that keeps rising |
| 3 | Pulse · tech house 3+3+2 hits | Drop · half-time, full hits on beats 1 and 3 |
| 4 | Chase | Drop 2 · the laser carries it, the lights stay very low |
| 5 | Build | |
| 6 | Drop | |

The EDM bank is written for bass music around 140–150 BPM whose drums play half-time. Its first three
scenes are the three parts of such a track, and each scene loops for as long as it plays:

- **Breakdown** is dim and calm: it breathes slowly between about 20 % and 45 % and drifts through
  three cool colors. No hits, no white.
- **Build** pulses on every beat, each pulse a little higher and warmer than the last, reaches full on
  the last beat of the fourth bar, then starts again from low. The pulse stays one per beat throughout. Between the pulses it comes back to 30 %,
  never lower.
- **Drop** hits at full on beats 1 and 3, with softer hits on 2 and 4 that follow Energy, one color per
  bar and a gold impact every 16 beats. Between the hits it comes back to 35 %, never lower, and it
  glows at that level while it waits for its downbeat.
- **Drop 2** is a second drop for the laser: the lights rest on a deep glow of about 4 % and are nudged
  on beats 1 and 3, never above 12 %, in one deep color that changes every 8 beats. No white.

**The laser on a pad.** With a laser in the light list, the **Laser** list under each pad says which
laser look the pad plays; choose another and it plays at once if the pad is playing, and Auto uses it
too. **Default** is for a pad without a look of its own: it plays the default look, whatever you make that. Breakdown and Build start on **Off**, Drop on **Drop** (a shape spinning and sliding from side
to side) and Drop 2 on **Dots sweep** (a row of dots sliding across and back). The other looks to try
are **Dots run**, **Shape spin**, **Shape sweep**, **Shape pulse**, **Calm** and **Groove**, and any
look you save on the bench appears in the list too. They are written for the Ehaho L2600's Shapes
library and never move the picture up or down. The app makes every movement itself, on the beat: the
real unit does not turn, zoom or move by itself, whatever its manual says about values above 127.

Breakdown, Build and Drop move between brighter and less bright and are never dark, also while one
changes to another; only Drop 2 keeps the lights very low. All four read well on a single light that
shows one color at a time, such as an LED rope. On a controller with six pads, the pads the EDM bank
has no scene for play its nearest one: pads 1–2 Breakdown, pads 3 and 5 Build, pad 4 Drop 2, pad 6
Drop.

**Variants.** Right-click Breakdown, Build or Drop and choose one of five under **Variants** (Ocean,
Sunset, Aurora, Candy and Spectrum for the Breakdown; Ladder, Heat, Runner, Pull and Sirens for the
Build; Rainbow, Inferno, Acid, Storm and Half-time for the Drop). They use many more colors than the
factory scenes and read right on any beat: nothing counts from a bar, and a Drop variant starts at once
instead of waiting for a downbeat. The one you choose becomes the pad's scene, for you and for Auto, and
takes over at once if the pad is playing; **Restore original preset** brings the factory scene back.

Pick the bank above the scene buttons. The **+** next to them adds a bank of your own that starts from
the House or EDM scenes; edit its pads like any other, and right-click it to rename or delete it.
Changing bank doesn't start a scene or change the tempo. A new
scene starts on the beat, so changes always land in time: a ring on the queued button fills until it
starts.

**Command search** (⌘K): type a few letters of a scene or an action (blackout, lights, banks, layouts,
Setup) and press Return.

**Performance controls:**

- **Master brightness**: everything, warm light included. At 0% no light comes out.
- **Warm light**: intensity of the white COB, independent of the colors. Shown only when a patched light
  has a white channel.
- **Energy**: movement, contrast and accents of the choreography. It is not a second dimmer.
- **Group levels**: one fader per group of lights in the patch, with the group's name (Left / Center /
  Right on the classic rig), to dose each position.
- **Customize faders**: right-click the faders (or the slider button in Layout mode) to hide faders or
  change their order. Master brightness always stays; a hidden fader keeps its level.
- **Movement speed**: ¼×, ½×, 1× or 2× of the tempo.
- **Flash (hold)**: a burst of warm light while you hold, two seconds at most.
- **Build → Drop (hold)**: hold during the build, release on the drop. The drop lands on the beat.
- **Stop**: fades to dark in one beat. Select a scene to start again.
- **Blackout** (**Esc** or **B**, always in the top bar): every channel to zero, immediately, and a red
  frame around the window. Esc always means blackout; B or a click resumes. Blackout survives a relaunch.

Under the tempo, the **scene miniature** shows the running scene's tracks and where the playhead is.
Click it to open that scene in the editor.

RAYS keeps the Mac awake while the output is on (the screen may still sleep) and reconnects to the same
interface by itself if it drops.

## Arrange the Live window

Press **Layout** to rearrange the window on a 12-column grid: drag a panel by its handle onto another to
swap them, drag its edge to resize, hide what you don't use. **Presets** give you *Classic*,
*Tempo on the right*, *Big stage* and *Minimal*. The layout is saved. The performance panel with
Blackout can't be hidden.

## Edit scenes

The pencil on a scene (or **Edit scene…**) opens the full-window editor. Built-in scenes keep their
originals: your changes are saved as an edited version (**EDITED**), and **Restore original preset…**
brings the factory one back. **Make a personal copy…** turns a scene into one of your own.

- The **rhythm grid** shows up to eight tracks on a shared time axis. Each track has its own step
  (1/4, 1/8, 1/16) and cycle; short cycles repeat. Click a cell to cycle strong → soft → off, drag to
  paint.
- The **inspector** on the right sets what the selected track does: **Lights** (which positions, RGB or
  warm light, segments, movement, direction, offset and color), **Hit** (envelope: attack, hold, release,
  floor and peak), **Timing** (push, pull, ramps) and **Mix** (how tracks combine, how soft hits follow
  Energy).
- **Scene settings** hold the name, palette, energy, speed, white and the three levels.

Nothing is written until **Save** (⌘S). **Cancel** (⌘.) restores the engine as it was; ⌘Z and ⇧⌘Z undo
and redo. The editor never turns the output on, but if it is already on, the lights follow your edits.

## Learn your laser on the bench

A laser's manual says what a channel is for, not what each value looks like. The bench is where you
find out. Add the **Laser** panel with **Layout**, press **Open bench** and keep **Live** on; with the
lights on, the real laser shows what the bench sends.

- **Explore** holds one control still. Choose it under **Control** (or press **Explore** on its row),
  then step through its values one at a time with **◀ ▶** or the arrow keys (Shift moves by ten). Once
  a control has names, the same keys go from name to name, and Shift moves a single value.
  **Walk** steps by itself, every 1 to 5 seconds, 1 to 16 values at a time, and stops at 255.
- **Name what you see.** Type a name and press **Name from here**: it covers this value and the ones
  after it up to the next name. The names you gave are listed under the box; press one to jump to
  where it starts. **Remove name** takes away the name over the current value.
- The first layer's plain controls come next: **Pattern set**, **Pattern**, **Colour**, **Size**,
  **Spin**, **Move sideways** and **Move up and down**. A control you have named gets a list of your
  names beside its slider.
- **Pattern type** (Ehaho L2600) chooses between the laser's two libraries, **Animations** and
  **Shapes**. A named pattern is a list of your names; a pattern without names is a number with a step
  back and forward. Names belong to the library they were given in.
- **Animate** opens the ways to make a control move by itself: step through a list of values on the
  beat, slide from one stop to the next (**Slides on the beat**: for a position that should move, not
  jump), run to the last stop and start again (**Loops on the beat**: for a spin, with the stops at
  0 and 127), or follow Energy. A control that moves reads as a sentence, such as *Dolphin → Star · every bar*.
- **Show all channels** has the second layer and every other channel.

Nothing is saved to a look until **Update look** or **Save as new look**. Names are saved as you give them.

## Controllers

Open **Setup → Controller**. The Stream Deck and the beat source come first; **MIDI controllers** is the
last block.

- **Akai APC40 mkII**: layout from Akai's published protocol.
- **Other MIDI controllers**: any controller described in `Controllers/` gets its layout and on-screen
  guide automatically. For anything else, press **Assign controls**, turn on *Listen to every MIDI input
  for “Learn”*, press **Learn** next to an action and move the control. Learned controls always win over a
  built-in layout. Faders use soft takeover: they act once they reach the value on screen.

A controller layout is one JSON file: see [Add a controller](adding-a-controller.md). Choosing scenes,
learning and plugging in a controller never turn the output on.

### Elgato Stream Deck MK.2

Plug the Stream Deck in and RAYS uses it by itself: there is nothing to install, and the keys start
with the layout below.
**Quit the Elgato Stream Deck app first**: only one app can use the deck at a time. You can plug and
unplug the deck while RAYS runs. The keys go blank when you quit RAYS.

| | 1 | 2 | 3 | 4 | 5 |
|---|---|---|---|---|---|
| **Top** | Pad 1 | Pad 2 | Pad 3 | Pad 4 | Pad 5 |
| **Middle** | Pad 6 | Bank | Auto | Flash (hold) | Build → Drop (hold) |
| **Bottom** | First beat | Play / Pause | Lights on/off | Stop | Blackout |

- **Pads** play the scenes of the bank on screen (in the EDM bank, pads 1–2 play Breakdown, 3 and 5
  Build, 4 Drop 2 and 6 Drop). Each key shows the scene's name on the scene's
  own colors: bright with a white border while it plays, with a blinking amber border while it waits
  for its beat, dim otherwise.
- **Bank** shows the bank's name and steps to the next bank. The scene that plays keeps playing.
- **Auto** hands the choice of scene to the music, or takes it back. While Auto follows the music the
  key is green and shows the part it reads (BREAKDOWN, BUILD or DROP). Amber lettering means Auto is on
  with nothing to follow: WAITING for music, or NO LISTEN when the beat source is neither *Listen* nor *rekordbox*. Grey and OFF otherwise. A pad or Build → Drop on the deck turns Auto off, as on screen.
- **Flash** and **Build → Drop** act while you hold them. Releasing Build → Drop starts the Drop.
- **First beat** shows the tempo and restarts the scene from its first beat, like the R key. With
  *Listen* as the beat source, a green dot means the beat is locked and an amber ring means RAYS is
  still searching.
- **Play / Pause** pauses the show and starts it again; Auto stays as it is. **Stop** fades to dark and
  turns Auto off. **Lights** (ON or OFF) and **Blackout** (red while on) do what the same buttons do
  on screen.

In **Setup → Controller → Stream Deck** you see whether the deck is connected, switch it off, and set
the brightness of the keys. **Keys** shows the deck as three rows of five: each key is a list, so any
function can go on any key, on several keys, or a key can stay **Empty** (dark). **Reset keys** brings
the layout above back. A Flash or Build held on a key while you give that key another function is ended
first. While the scene editor is open, the pads, Bank, First beat, Play / Pause
and Build do nothing, so a key cannot replace the scene you are editing; Flash, Lights, Stop and
Blackout always work.

## Keyboard shortcuts

| Key | Action |
|---|---|
| Esc | Instant blackout |
| B | Blackout on/off |
| Space | Lights on/off |
| 1–6 | Scenes of the visible bank (1–4 in the EDM bank) |
| R | Restart the scene from its first beat (align the downbeat) |
| ⌘K | Command search |
| ⌘S | Save in the editor |
| ⌘. | Cancel the editor, close Setup |
| ⌘Z / ⇧⌘Z | Undo / redo in the editor |

## Where your data lives

Everything is plain JSON in `~/Library/Application Support/RAYS/` (older versions used
`Light System/`; RAYS moves it on first launch): `patch.json`, `preferences.json`, `midi.json`,
`custom-scenes.json`, and your own `Profiles/` and `Controllers/`. Files are written atomically. A file
that can't be read is kept aside as `<name>.unreadable.json` and reported in Setup, never overwritten.
Setup shows the exact folder (*Data saved in …*).

RAYS has no account, no analytics and no update check. It only talks to your local network and, for
Ableton Link, to the apps in the same Link session.

## Troubleshooting

**The preview moves but the lights don't.** Check that the status says *Output on* and not blackout.
In Setup → Network, check that the node is selected and reachable (**Web page** should open). Check that
the universe in the patch matches the node's output port, and that the fixture is in DMX mode with the
same channel count as its profile.

**Colors are wrong or a light does something else.** The DMX mode on the fixture doesn't match the
profile, or two fixtures overlap. Run the 5-second test on each light.

**No node is found.** Discovery uses broadcast: some managed networks block it. Use **Use manual IP**,
or connect the Mac directly to the node.

**Pro DJ Link sees no console.** Mac and consoles must be on the same network (a switch is enough).
Close other apps that use Pro DJ Link ports, such as Beat Link Trigger or rekordbox's Link features;
RAYS reports a port conflict. Only builds made from source without the Beat Link helper lack Pro DJ Link.

**The lights are a beat late or early.** Press **R** on the downbeat. If they are consistently late,
check the latency compensation of your DJ software's Link settings.

Still stuck? Ask in [Discussions](https://github.com/gasparoff/rays/discussions) or open an
[issue](https://github.com/gasparoff/rays/issues/new/choose).

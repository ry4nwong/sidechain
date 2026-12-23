# Changelog

All notable changes to Sidechain are documented here.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the
project uses [Semantic Versioning](https://semver.org/).

## [Unreleased]

The app is called **Sidechain** from here on. Until December 2026 it was called RAYS, the name of the
project it began as a fork of; the entries below were written under that name and now say Sidechain.

### Changed
- **New name, icon and wordmark: Sidechain.** The app is `Sidechain.app` with the identifier `io.github.ry4nwong.sidechain`. At the first launch your saved files move from `~/Library/Application Support/RAYS` to `~/Library/Application Support/Sidechain` (a link is left at the old name, so an older build still finds them), and the window layout and the other small settings are copied from the old identifier. macOS asks again for the permissions it had given the old app: Bluetooth, listening to the Mac's audio, and the local network.
- **Scene editor: one simple screen.** The pencil on a scene now opens one screen: the scene's three colors, a rhythm (six ready-made ones, and a bar of sixteen steps to draw your own), a feel (Punch, Pulse, Swell or Steady) and, for a pad on a rig with a laser, the pad's laser look. The editor as it was (tracks, targets, hit shapes, zones) is behind **Advanced** in the header. A scene built there opens with its colors; choosing a rhythm or a feel replaces its tracks, and ⌘Z brings them back. A new scene starts as every beat with a punch.
- **Stage: a tidy stage instead of the room.** The lights stand in one row from left to right, a laser throws its beams straight up, and a rope is a glowing line along the floor. Where a light hangs, how it is turned and how large it is are no longer drawn; the patch keeps those values.
- **My scenes is a tab of the Scenes panel.** The separate My scenes panel is gone. The **+** above the pads now has **New scene**, next to **New bank from House** and **New bank from EDM**; once you have a scene of your own, a **My scenes** tab appears beside the banks with one pad per scene, and keys 1–9 play them while it shows. A saved window layout keeps its other panels where they were.

### Added
- rekordbox beat source: the loaded track is drawn bar by bar in Setup › Controller, under Auto scenes: a row for the bass and a row for the mids, each bar coloured by what Sidechain plays for it (Breakdown, Build, Drop), with the bar that plays marked. A line across each row says how much of that band a bar needs to count towards a Drop: drag it up when a busy build sets the laser off too early, down when a drop is missed. The lines apply to every track and are saved; **Reset lines** puts them back.
- rekordbox beat source: decks 3 and 4 are read as well, so the master deck is followed on a four-channel controller. They are read where rekordbox keeps them next to decks 1 and 2, and worked on a four-channel controller.
- With rekordbox as the beat source, Setup › Controller shows Auto under it as well: the switch, the pad each part of a track plays (Breakdown, Build, Drop) and the Energy boost. Before, those could only be changed with Listen selected.
- Performance faders follow the rig: one level fader per group of lights in the patch, named after the group, and Warm light only when a light has a white channel. The classic three-position rig keeps today's six faders.
- Customize faders: right-click the faders, or use the slider button in Layout mode, to hide faders or change their order. Master brightness always stays; hidden faders keep their level.
- Your own scene banks: the **+** beside the bank picker adds one that starts from the House or EDM scenes; right-click it to rename or delete it. The number keys (1–6, or 1–4 in a bank that starts from EDM), the Stream Deck pads and the Build → Drop gesture play the bank you pick; each pad is edited, restored and copied like the built-in ones.
- Hold still when the music stops (Setup › Controller, with Listen; on from the start): when you cut the music or a track ends, the lights ease to a dim, still glow in the scene's color and the laser goes dark, and they are back the moment the music is. The stage reads "No sound · lights hold still" meanwhile. Turn it off to try scenes without music; it is off while the scene editor is open.

- The laser bench is shorter and has an **Explore** strip for learning what a laser really does: choose a control, step through its values one at a time with **◀ ▶** or the arrow keys (Shift for ten), or press **Walk** to let the bench step by itself, and type a name for what you see. A name covers its value up to the next name; names are saved with the laser settings and shown wherever the bench describes a value. The bench now starts with the first layer's plain controls (Pattern set, Pattern, Colour, Size, Spin, Move sideways, Move up and down); a control with names gets a list of them, **Animate** opens the ways to make a control move by itself, and every other channel is under **Show all channels**. A control that moves by itself reads as a sentence, such as "Dolphin → Star · every bar". A control with names is stepped from name to name (Shift for a single value), and the same name given to values in a row is one name.
- A control of a laser look can **slide**: under **Animate**, **Slides on the beat** moves from each stop to the next in a straight line instead of jumping, and back to the first after the last, so two stops are a movement there and back. Meant for the position controls; steps and a slide keep their list when one is turned into the other.
- The Ehaho L2600's two pattern libraries, as found on the real unit: **Pattern type** on the bench chooses **Animations** or **Shapes** (the group channel at 0 or 240), patterns of the shapes are numbered 0 to 127, and the names you give a pattern belong to the library it was seen in.
- A control of a laser look can **loop**: under **Animate**, **Loops on the beat** moves smoothly to the last stop and starts again at the first, instead of sliding back. On the L2600, whose angle values 0 to 127 are one full turn, that is a spin that keeps going one way. Steps, a slide and a loop keep their list when one is turned into another.
- Five more laser looks for a drop, each with one kind of movement: **Dots sweep** (a row of dots sliding across and back, a crossing a beat), **Dots run** (the dots running one way, across in two beats and from the start again), **Shape spin** (once round every two beats), **Shape sweep** and **Shape pulse** (large on every beat, small in between). Saved looks from before get them once; delete the ones you do not want.
- With a laser in the light list, a **Laser** list under each pad says which laser look the pad plays and lets you choose another, or **Default** to follow the default look. It plays at once if the pad is playing, and Auto uses it too.
- **rekordbox** as a beat source (Setup › Controller, experimental): while rekordbox 7.2.18 runs on the same Mac (Apple silicon or Intel), Sidechain takes the tempo, the beat and beat 1 of the bar from rekordbox's master deck and its beat grid, without listening. Every bar of a track is named Breakdown, Build or Drop from the bass in it, so Auto changes scene exactly on the bar; while a deck is paused the lights keep the last tempo, and a Drop steps down to Breakdown after a second. rekordbox has to be re-signed once with `Scripts/resign-rekordbox.sh`, which changes your copy of rekordbox, and the app is now signed with the debugger entitlement that reading needs: read [docs/rekordbox.md](docs/rekordbox.md) first. Sidechain does not fall back to Listen by itself, and Intel Macs and other rekordbox versions are not supported yet.
- Variants of the EDM pads to try: right-click **Breakdown**, **Build** or **Drop** in the EDM bank and choose one of five under **Variants**. Each uses many more colours than a palette of three and reads right on any beat: nothing in it counts from a bar, and a Drop variant starts at once instead of waiting for a downbeat. Choosing one saves it as the pad's scene, and it takes over at once if the pad is playing; **Restore original preset** brings the factory scene back.

### Changed
- rekordbox beat source: a Drop now needs strong bass **and** strong mids in a bar, not bass alone. A fakeout that keeps a low rumble for a few bars before the drop used to be read as the drop itself (the laser fired four bars early); it is Build now, and the Drop starts where the full sound comes back.
- The main window always scrolls: a panel that ends up under the window's lower edge, such as the Laser panel at the bottom of a tall layout, is reached by scrolling instead of by making the window taller. The top bar stays in place and the panels scroll under it. While everything fits, nothing changes: the stage takes the free height. When it does not fit, the stage keeps a height of 300 points and the rest scrolls.
- The starter laser looks draw from the L2600's **Shapes** library instead of its cartoon animations, whose first thirty pattern values were all one dolphin on the real unit. **Calm** is one shape turning slowly, **Groove** the shape and a row of dots in turn, a bar each, and **Drop** the shape spinning once every two beats while it slides from side to side and back in a bar. Nothing moves up or down. Every movement is made by the app, frame by frame: on the real unit the values the manual gives for turning, zooming and moving by itself (above 127) leave the picture standing. A starter look you never changed is replaced in your saved looks; one you edited on the bench is kept as it is.
- **Drop 2** of the EDM bank plays the new **Dots sweep** look instead of Drop, so the second drop does not repeat the first. If you had given Drop 2 another look, or changed the Drop look, your choice stays.
- The Club 130–138 bank is now **EDM**, with three scenes written for bass music around 140–150 BPM: **Breakdown** (a slow glow, no hits), **Build** (a 16-beat loop that keeps rising, one pulse per beat throughout) and **Drop** (half-time: full hits on beats 1 and 3, softer hits on 2 and 4). They move between brighter and less bright and are never dark, also while one changes to another: Breakdown stays between about 20 % and 45 %, Build never falls below 30 % and Drop never below 35 %, where it also glows while it waits for its downbeat. Each one loops for as long as it plays and reads well on a single light that shows one color at a time. Pocket, Shuffle, Jack and Drive are gone. The bank shows its pads everywhere (the scene buttons, the Auto pickers, search, the laser bench) on keys 1–4; Stream Deck pads and saved settings that name the old slots play the nearest pad (slots 1–2 Breakdown, 3 and 5 Build, 6 Drop). Saved files keep loading: the bank keeps its id, and edits of its pads stay in `custom-scenes.json`.
- The EDM bank has a fourth pad, **Drop 2** (slot 4), a second drop for the laser: the lights rest on a deep glow of about 4 % with a soft nudge on beats 1 and 3, never above 12 % and never white, and on a rig of bars the nudge travels slowly across the stage. Its starter laser look is Dots sweep, which is always on, so the laser is lit while it plays.
- Auto reads **Breakdown**, **Build** and **Drop** from the true loudness of the music instead of comparing the bass with the loudest part heard recently. The meter in Setup › Controller is a fixed scale (100 % = 0 dB, 0 % = 30 dB below), with a Bass light, and the two thresholds are **Build starts at** (63 %, −11 dB) and **Drop starts at** (80 %, −6 dB), shown in percent and decibels. A drop needs bass as well; Auto follows whenever Listen hears music, without waiting for a locked beat. Thresholds saved for the old meter are not carried over: both start at their new defaults. Energy boost follows the same thresholds.
- House pads now have the same scene model as EDM pads: they open in the editor with their name and colors, and Restore original brings back both. An untouched House pad still plays exactly as before. Existing scenes and edits are kept; `custom-scenes.json` gains a `banks` key only once you add a bank.
- The loudness meter of Auto is fast up and slow down: it reads the higher of the average of the last 0.4 s and of the last second, so a drop is read within about a tenth of a second instead of three to six tenths, and the reading still does not dip between two hits. The listener reports to the screen and to Auto thirty times a second instead of ten.
- Stream Deck keys can be rearranged in Setup › Controller: any function on any key, on several keys, or a key left empty, with **Reset keys** to bring the starting layout back. The layout is saved in the preferences; older preferences load the starting layout.
- Setup is laid out as flat sections with the same gap on every tab, parted by a thin line; only a form that opens inside a section (adding lights) is drawn as a card. Auto has its own section under Beat source.
- Setup has its own switches, buttons, dropdowns and text fields in the app's colours instead of the system ones. In **DMX output** each output shows one line of what it is for, with the long explanation under **More info**; the Bluetooth light is switched on beside its title, names the light it copies (a choice appears only when there is more than one), and tests with three colour buttons. In **Lights** the list of lights comes first, the form that adds lights opens with **Add light**, and the confirmation reads **I've set the mode and address on each light to match this list**. In **Controller** the Stream Deck is switched on beside its title, the thresholds of Auto are dragged on the loudness meter itself, **Lights earlier / later** is now **Light timing** and **Music drives Energy** is now **Energy boost**, and the explanations of Listen and Auto are under **More info**.
- Words that were Italian whatever the language are English now: the generic profiles read **Generic** (Generic RGB · 3 CH…), the tracks a House preset starts from in the scene editor are Kick, Offbeat, Warm wave and so on, a light you add is labelled Light 1, the lights of the reference rig are left, center and right, the hint for a direct cable to the Art-Net node is in English, the **Tempo** tab of a track in the scene editor is **Timing**, and the editor writes 0.10 instead of 0,10. Rigs you confirmed stay confirmed, and saved scenes and patches keep the names they have.

### Removed
- Pro DJ Link / CDJ support and its bundled Beat Link helper are gone: the **Automatic** and **Console** beat sources, the deck choice and the Java helper that the build used to bundle. A saved "Automatic" or "Console" source now loads as **Listen**; the rest of the preferences is kept.
- The **MIDI Clock** beat source is gone. A saved "MIDI Clock" source now loads as **Listen**. The beat sources are now **Link only**, **Listen** and **rekordbox**.
- The **sACN (E1.31)** output is gone from Setup › DMX output. Preferences that chose it now load with the **Open DMX cable**, the output of a fresh install, and with the lights switched off: they were on for another output, so they stay off until you turn them on. Its saved settings are ignored and the rest of the file is kept.
- The **DMX USB Pro** output (ENTTEC DMX USB Pro and compatibles) is gone as well. Preferences that chose it now load with the Open DMX cable, which looks for the first cable it finds unless you had picked one for it.
- The **Art-Net** output is gone too, and with it the node list, the manual IP address, the **Prepare light network** button that changed a network adapter with an administrator password, and the **ENTTEC** pill in the top bar. The one output is the **Open DMX cable**: Setup › DMX output shows its device and universe, with no protocol to choose. Preferences that chose Art-Net now load with the cable and with the lights switched off. The app no longer asks for an administrator password for anything. If an older build added the address 192.168.0.20 to an Ethernet adapter with that button, it is gone after the next restart; to take it away sooner, run `sudo ifconfig enN inet 192.168.0.20 -alias` with the adapter's name.
- **MIDI controllers** are gone: the Xone:K2 and Akai APC40 mkII layouts, layouts in `Controllers/`, **Assign controls** and **Learn** in Setup › Controller, soft takeover and LED feedback. Setup › Controller keeps the Stream Deck, the beat source and Auto; the keyboard shortcuts and the Stream Deck work as before. A `midi.json` and a `Controllers/` folder left in Application Support are no longer read and are not touched. The Controller tab of Setup no longer has a dot: it only ever lit for a MIDI controller.
- The **Italian translation** and the **Language** choice in Setup › Advanced are gone, along with the Restart now button and the Italian user guide: Sidechain is English only. A language chosen earlier has no effect; the app opens in English.

## [0.2.0] - 2026-11-24

Signed and notarized app, composable Live window, user guide.

### Added
- User guide in English (`docs/manual.md`), from install to a show, linked from the README.
- Live window layout: press Layout to reorder, resize and hide panels on a 12-column grid, or pick a preset (Classic, Tempo on the right, Big stage, Minimal). The layout is saved; the performance panel can't be hidden.
- Blackout always in the top bar, with a red frame around the window while it is on.
- Command search (⌘K): type a few letters of a scene or an action (blackout, lights, banks, layouts, Setup) and press Return.
- Countdown ring on a queued scene button: it fills until the scene starts on its beat or downbeat.
- Click a light in the stage preview (Shift for more) to select it: a bar shows where it is patched and the brightness of its position.
- The stage preview draws every light as it looks, from its profile: PARs with their LED array, bars and pixel strips, LED panels, spots and moving heads on their yoke, blinder cells, besides the Varytec mirrors. Each zone and white emitter is coloured from the DMX values, in the order the profile declares.

### Changed
- Play and Pause: Sidechain opens with the show paused, the saved scene ready but nothing moving until you press Play (top bar or ⌘K) or a scene pad. Pause fades to dark in one beat and Play starts the same scene again on the beat. Blackout stays separate.
- Smaller, uniform corner radii across the app: one shared scale (10 points for panels, 6 for controls, 4 for chips) instead of values from 3 to 18 and pill shapes. Controls on the same row share one height: the top bar status boxes, Layout, Setup, search and Blackout are all 40 points high.
- Saved files now live in `~/Library/Application Support/RAYS` (the app's name at the time). An existing `Light System` folder is moved there on first launch and a link is left at the old path, so nothing is lost and older builds still find it.
- The app appears under its own name on the Pro DJ Link network and in macOS MIDI, instead of the old project name.
- The app is signed with a Developer ID and notarized by Apple: it opens with a double click, no more Open Anyway ([docs/releasing.md](docs/releasing.md)).

### Fixed
- A damaged `midi.json` or `preferences.json` is copied aside and reported in Setup instead of being overwritten by the next save.
- Save errors are shown in the app instead of being ignored.
- DMX USB Pro output no longer blocks the 30 Hz engine while a frame is written.

## [0.1.0] - 2026-11-23

First public release.

### Added
- First open-source release under the MIT license.
- Output drivers: Art-Net (default), sACN / E1.31, ENTTEC DMX USB Pro and compatibles. Chosen in Setup.
- MIDI Clock as a beat source, next to Ableton Link and Pro DJ Link.
- Controller layouts as JSON (`Controllers/`): any described MIDI controller gets bindings, LED feedback and an on-screen guide.
- Community fixture profiles as JSON (`Profiles/`), with automatic validation in the test suite.
- Varytec Event Par, LED Pad 7 RGBWA / RGBWAUV profiles and generic RGBA/RGBWA/UV profiles.
- English user interface, with Italian as the first translation (`Localization/`). Profile names and notes stay as published by the manufacturer.
- Contributor docs, issue and PR templates, CI on macOS.
- Release workflow: pushing a `v*` tag publishes `Sidechain.app` (Apple silicon) on GitHub Releases; CI also builds the app for every change.

### Changed
- Core split into `SidechainOutput`, `SidechainTempo`, `SidechainCore`, `SidechainControl`, `SidechainEngine` modules; the app lives in `Sources/App`.
- `Scripts/build-app.sh` builds without the Beat Link helper (Pro DJ Link then unavailable) instead of failing; the bundled license notice now covers public distribution.
- Bundle identifier is now `io.github.ry4nwong.sidechain`. Saved patches and scenes are kept; the remembered scene bank and internal BPM reset once.

### Fixed
- A light test (Setup → Lights) no longer clears an active blackout or arms the output during blackout; the test buttons are disabled while blacked out.
- DMX USB Pro writes are bounded (20 ms per frame): a stalled widget can no longer hold the engine queue and delay blackout or shutdown.

### Security
- The Art-Net node list is capped at 64 entries, so a flood of fake ArtPollReply packets can't grow memory; fresh and selected nodes are never evicted.
- The adapter name in the administrator command for the direct cable is checked byte by byte (a trailing newline used to pass the old pattern).
- Release builds launch the Beat Link helper only from their own bundle.
- GitHub Actions are pinned to commit SHAs (Dependabot keeps them current) and checkouts don't keep the token.
- `SECURITY.md` explains scope and how to verify a release; `docs/security.md` describes the security model.

## Before 0.1.0

Private builds were numbered 1.x; the public project restarted at 0.1.0. The last one (1.5.5,
2026-10-31) had: House and Club 130–138 scene banks, full-screen scene editor
with shared rhythm grid, Xone:K2 Classic and Live v2 layouts, auto-reconnect, display-sleep protection.

[Unreleased]: https://github.com/gasparoff/rays/compare/v0.2.0...HEAD
[0.2.0]: https://github.com/gasparoff/rays/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/gasparoff/rays/releases/tag/v0.1.0

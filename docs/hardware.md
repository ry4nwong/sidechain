# Hardware compatibility

**Verified** = tested by the maintainers on real hardware. **Unverified** = implemented from the
public specification or the manufacturer's manual, covered by unit tests, but not yet tested on
the device. Reports are very welcome: open a
[hardware report](../../../issues/new?template=hardware-report.yml).

## DMX outputs

Choose the output in Setup → Rete → **Uscita DMX**. Art-Net is the default.

| Output | Devices | Status | Notes |
|---|---|---|---|
| Art-Net 4 (ArtPoll discovery, unicast ArtDmx) | ENTTEC ODE MK3 | ✅ Verified | Reference setup |
| Art-Net 4 | Other Art-Net nodes | 🟡 Unverified | Should work; ENTTEC nodes are auto-selected |
| sACN / ANSI E1.31 | Any E1.31 receiver | 🟡 Unverified | Multicast 239.255.x.y or unicast; priority 0–200; source name "RAYS"; Art-Net 0 → sACN 1 by default (switchable to Art-Net 1 → sACN 1). No universe discovery or synchronization packets |
| ENTTEC DMX USB Pro protocol (label 6) | ENTTEC DMX USB Pro, DMXking ultraDMX Pro / Micro and other compatible widgets | 🟡 Unverified | Appears as `/dev/cu.usbserial-*` with macOS's built-in FTDI driver. One universe |
| Open DMX (FTDI cable without a processor) | ENTTEC Open DMX USB, DSD TECH SH-RS09B and other FT232R + RS-485 cables | 🧪 Experimental in this fork, unverified | Appears as `/dev/cu.usbserial-*`, like a DMX USB Pro: choose the type in Setup. One universe. See below |

**Open DMX cables (experimental in this fork).** An Open DMX cable has no microcontroller: the
computer generates the DMX signal itself (250 kbaud, 8N2, a break of at least 88 µs and a
mark-after-break before every frame, refreshed continuously). RAYS does this through macOS's
built-in FTDI serial driver: the baud rate is set with `IOSSIOSPEED`, the break with
`TIOCSBRK`/`TIOCCBRK`, then the start code and 512 slots are written, one frame for each engine
frame (30 a second; a full frame takes 22.6 ms on the wire, so about 38 a second is the limit).

What is and isn't known:

- The driver is written from the DMX512 standard and covered by unit tests with a fake port and
  pseudo-terminals. **It has not been tested with a cable or a fixture.**
- The break and the mark-after-break are never shorter than 176 µs and 12 µs. How much longer
  they are depends on user-space scheduling and on the USB round trip to the cable (about a
  millisecond each); the FTDI latency timer can only be tuned through FTDI's proprietary D2XX
  library, which RAYS does not use. Long breaks are legal, but if the built-in driver handles
  them badly the result is flicker, dropped channels or no output at all.
- The cable has no memory, so RAYS keeps the line alive: from the first time the output is
  turned on, the last frame is sent again about 26 times a second for as long as RAYS is open
  (a black frame while the output is off). Before that first time, when RAYS quits or the Mac
  sleeps, and after the cable was unplugged, the line is silent until the output is on again.
  A fixture without DMX does what it is set to do: hold the last frame, go dark, or run its own
  programme. Check that setting, above all on lasers.
- A DMX USB Pro and an Open DMX cable can't be told apart in the device list. With the wrong
  type chosen nothing useful reaches the lights.
- If a frame can't be sent within 100 ms the port is closed and reopened two seconds later; the
  reason is shown under the device picker in Setup.

For a live show an interface with its own processor (DMX USB Pro protocol, Art-Net, sACN) remains
the safer choice.

## Fixtures

All fixture profiles are JSON files in `Profiles/` (see [Add a fixture](adding-a-fixture.md)).
Strobe, macro, programme, sound and UV channels are always kept at 0.

The Open Fixture Library import (`Scripts/import-ofl.py`) only takes modes with RGB channels
whose other channels are harmless at 0 (or a shutter with a documented "open" value, which is
held there). Modes where 0 would select a colour macro, an effect or an undocumented strobe are
skipped, as are moving heads, scanners, lasers and fog machines.

| Fixture | Modes | Status |
|---|---|---|
| Varytec Retro Blinder TRI 180 | 5 ch, 8 ch | ✅ Verified |
| Varytec Retro Blinder TRI 380 | 5 ch, 25 ch | ✅ Verified |
| Varytec Event Par IP65 4in1 14x8W | 4, 7, 9 ch | 🟡 Unverified (official manual) |
| Varytec LED Pad 7 7x10W 5in1 RGBWA | 5, 6, 9 ch | 🟡 Unverified (official manual) |
| Varytec LED Pad 7 7x10W 6in1 RGBWAUV | 6, 7, 10 ch | 🟡 Unverified (official manual; UV kept at 0) |
| Generic RGB, RGBW, Dimmer+RGB, Dimmer+RGBW | | ✅ Built in |
| ~110 fixtures from American DJ, Ayra, BeamZ, Cameo, Chauvet DJ, Elation, Eurolite, Fun Generation, Martin, Showtec, Stairville, Varytec | ~320 modes | 🟡 Unverified, converted from the [Open Fixture Library](https://open-fixture-library.org) (`Profiles/ofl/`) |
| Generic RGBA, Dimmer+RGBA, RGBWA, Dimmer+RGBWA, Dimmer+RGBWA+UV, 2-zone RGB bar | | 🟡 Generic profiles |

## MIDI controllers

| Controller | Status | Notes |
|---|---|---|
| Allen & Heath Xone:K2 (Classic, Live v2) | ✅ Verified | Built-in layouts, LED feedback, on-screen guide |
| Akai APC40 mkII | 🟡 Unverified | Layout from Akai's APC40 Mk2 Communications Protocol v1.2 (Generic Mode, RGB pad feedback) |
| Controllers with a layout in `Controllers/` | 🟡 Unverified | Routed from JSON; LED feedback when described ([guide](adding-a-controller.md)) |

Not shipped yet, and why (contributions with a hardware test are welcome):

| Controller | Reason |
|---|---|
| Novation Launchpad Mini mk3, Launchpad X | Pads only send a fixed note grid in Programmer mode, which a host must select with SysEx when it connects; layouts cannot send SysEx yet |
| Novation Launch Control XL mk2 | The official programmer's reference documents the LED protocol, not the factory-template CC/note numbers |
| Korg nanoKONTROL2 | Korg's MIDI implementation documents the scene format, not the factory CC assignments |
| Akai APC mini mk2, MIDImix; Behringer X-Touch Mini; Allen & Heath Xone:K1/K3 | No official MIDI specification found that we could check the numbers against |
| Any other MIDI controller | ✅ | MIDI Learn; enable "listen to all MIDI inputs" in Setup |

## Tempo

| Source | Status | Notes |
|---|---|---|
| Ableton Link | ✅ Verified | Always on |
| Pioneer Pro DJ Link (CDJ / XDJ) | ✅ Verified | Via the bundled Beat Link helper; beats feed the Link timeline |
| MIDI Clock (24 ppqn, Start/Stop/Continue, Song Position) | 🟡 Unverified | Opt-in beat source; listens to every MIDI input; beats feed the Link timeline |
| Internal clock / tap tempo | ✅ | |

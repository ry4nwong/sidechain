<p align="center">
  <img src="Assets/sidechain-logo.png" alt="" width="96">
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Assets/sidechain-wordmark-white.png">
    <img src="Assets/sidechain-wordmark-black.png" alt="Sidechain" width="360">
  </picture>
</p>

<h3 align="center">Your lights, sidechained to the track.</h3>

A fork of [RAYS](https://github.com/gasparoff/rays) by Manuel Gasparini, trimmed and extended for a
DJ playing bass music from rekordbox on a laptop. It drives any DMX light that has a profile; it is
built and tried on a small laser and an LED rope. It has gone its own way and is not kept in step
with the original project.

## The setup it is built for

| Part | What |
|---|---|
| DJ software | rekordbox 7.2.18 on the same Mac, with a Pioneer DDJ-FLX6 |
| Mac | Apple silicon or Intel, macOS 14 or later |
| Laser | Ehaho L2600, 34-channel mode, DMX address 1 |
| DMX cable | An Open DMX USB cable (DSD TECH SH-RS09B) |
| LED rope | A 24 V RGB rope on an ELK-BLEDOM Bluetooth box, or the same rope on a DMX decoder at address 35 |
| Controller | Elgato Stream Deck MK.2 (optional) |

## What it does

- **Follows rekordbox exactly.** With **rekordbox** as the beat source, Sidechain reads which track is on
  the master deck, its tempo and where the playhead is, and takes the beat grid from rekordbox's
  analysis files. Tempo, beat and beat 1 of the bar are rekordbox's own: nothing is listened to or
  guessed. All four decks are read. Setup and
  limits: [docs/rekordbox.md](docs/rekordbox.md).
- **Knows the drop before it plays.** From the bass and the mids of every bar of the track, Sidechain
  names each bar Breakdown, Build or Drop. With **Auto** on, the scene changes exactly on the bar.
  A fakeout that keeps a low rumble before the drop stays Build. The two lines that decide what
  counts as a drop can be dragged on a bar-by-bar picture of the loaded track.
- **Listens when rekordbox is not the source.** **Listen** hears whatever the Mac plays (Spotify,
  YouTube), finds the tempo and reads Breakdown, Build and Drop from the loudness and the bass.
- **An EDM bank** of four pads (Breakdown, Build, Drop, Drop 2), each with looks to choose from
  under the pad.
- **The laser is for drops.** Each pad has a laser look. The looks draw from the unit's Shapes
  library and are moved by the app (spin, sweep, pulse), since this laser moves nothing by itself.
  A **laser bench** steps through every channel so the unit can be learned and named.
- **The rope over Bluetooth.** One light of the list is mirrored to the rope's Bluetooth box.
- **A preview that tells the truth.** The stage view shows the DMX that goes out, also with no
  light connected.
- **Hands on.** Stream Deck keys you arrange, keyboard shortcuts, Flash, Blackout on Esc.

The user guide is [docs/manual.md](docs/manual.md).

## Build and run

Requirements: macOS 14+, Xcode 16 or a Swift 6 toolchain.

```sh
git clone --recursive git@github.com:ry4nwong/sidechain.git
cd sidechain
make bootstrap   # Ableton Link submodule
make test        # about 1,240 tests, no hardware needed
make build       # builds dist/Sidechain.app for this Mac
open dist/Sidechain.app
```

For an Intel Mac from an Apple silicon one:

```sh
SIDECHAIN_ARCH=x86_64 SIDECHAIN_DIST="$PWD/dist-intel" Scripts/build-app.sh
```

The app is signed ad hoc: open it the first time with right-click › Open. For the rekordbox beat
source, rekordbox must be re-signed once with `Scripts/resign-rekordbox.sh`
([what that changes](docs/rekordbox.md)).

## Hardware and sources

| Type | Supported | Status |
|---|---|---|
| DMX output | Open DMX USB cables (FTDI cables without a processor) | works with the laser on this setup |
| Laser | Ehaho L2600, 34-channel mode | patterns and static angle, position and size checked on the unit |
| Lights | Generic RGB / RGBW profiles, an RGB rope, and about 320 modes from the [Open Fixture Library](https://open-fixture-library.org) | from manuals, mostly untried here |
| Bluetooth | ELK-BLEDOM boxes (one colour at a time) | works with the rope |
| Controller | Elgato Stream Deck MK.2 | driven directly, nothing to install |
| Beat source | rekordbox 7.2.18 on the same Mac | works on Apple silicon and Intel, with four decks |
| Beat source | Listen (what the Mac plays) | works |
| Beat source | Ableton Link | from the original project |

Details and what is not supported: [docs/hardware.md](docs/hardware.md).

## How it works

```
 rekordbox ─┐                                                   ┌─► Stage preview
 Listen ────┼─► Tempo ─► Scene sequencer ─► DMX composer ───────┤
 Link ──────┘   (one     (choreographies)   (patch + profiles)  ├─► Open DMX cable ─► lights
                timeline)                                       └─► Bluetooth light
 Stream Deck, keyboard, Auto ──┘
```

Every beat source feeds one timeline (an Ableton Link session), so the lights always run on a single
clock. The engine runs at 30 Hz on its own queue and never waits for the UI. Everything except the
app target is unit-tested without hardware.

| Module | What lives there |
|---|---|
| `Sources/Output` | The Open DMX cable's driver, the Bluetooth light's protocol, the `OutputDriver` protocol. |
| `Sources/Tempo` | The timeline's types, tap tempo, Listen's beat and loudness analysis, and rekordbox: its analysis files, the rule that names the bars, and the follower. |
| `Sources/Core` | Fixtures, patch, profiles, scenes, the EDM bank and its looks, laser looks, sequencer, DMX composer, stage geometry. |
| `Sources/Control` | The Stream Deck: its reports, the key layout and what each key shows. |
| `Sources/Engine` | The 30 Hz `LightEngine`, the show session, Auto, and the JSON config store. |
| `Sources/App` | The SwiftUI macOS app: windows, Setup, and the services that touch the system (audio, Bluetooth, rekordbox's memory, the Stream Deck). |
| `Profiles/` | Fixture profiles (JSON), bundled into the app. |

More in [docs/architecture.md](docs/architecture.md) and the [design decisions](docs/adr/README.md).

## Removed from the original

Taken out because this setup does not use them: Pro DJ Link (CDJ/XDJ) support and its Java helper,
the MIDI Clock beat source, the Art-Net, sACN and ENTTEC DMX USB Pro outputs (with Art-Net went the
network setup screens and the helper that changed a network adapter with an administrator
password), MIDI controllers (Akai APC40, Xone:K2, Learn), and the Italian translation with its
language switch. Settings files saved before the removal still load: a removed beat source loads as
Listen, a removed output as the Open DMX cable with the lights switched off.

## Known limits

- The rekordbox source works with **rekordbox 7.2.18 only**, and only after rekordbox is re-signed.
  A rekordbox update undoes both.
- It follows the **master deck** only, and it hears nothing: a pulled fader or a bass cut is not seen.
- A build that is as full as its drop reads as a drop.
- The laser's built-in movement values do nothing on this unit; only what the app moves, moves.

## Safety

Sidechain can drive strobes, high-power blinders and a laser. Built-in scenes never trigger fixtures'
internal strobe or sound programs, and Esc always means blackout. Never aim the laser at people.

## Credits and license

RAYS is created by **Manuel Gasparini** ([@gasparoff](https://github.com/gasparoff)); this fork builds
on his work. The source code is [MIT](LICENSE). Built apps include Ableton Link (GPLv2+). The memory
locations for rekordbox come from the rkbx_link project. See
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Not affiliated with Ableton, AlphaTheta, Pioneer DJ,
Elgato, ENTTEC or Ehaho.

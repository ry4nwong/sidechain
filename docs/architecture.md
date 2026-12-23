# Architecture

## Data flow

```
Tempo sources                Engine (30 Hz, serial queue)              Outputs
─────────────                ────────────────────────────              ───────
Ableton Link ──┬─► Tempo ─► SceneSequencer ─► Choreography/SceneProgram ─► DMXComposer ─► OutputDriver (Open DMX cable) ─► lights
Internal clock ┘                 ▲                                         │
Stream Deck, keyboard ───────────┘                                         └─► LatestMailbox ─► Stage preview
```

- **One source of truth for light.** The preview decodes the same composed DMX universes that
  are sent on the wire, so what you see is what the fixtures receive.
- **Engine never blocks.** UI receives only the latest frame (`LatestMailbox`); the cable's
  serial port is written from its own queue.
- **Data is plain JSON** in `~/Library/Application Support/Sidechain/`, written atomically.

## Modules

Lower layers never import higher ones. Everything except `SidechainApp` and `LinkBridge` is
Foundation-only and runs in `swift test` without hardware.

```
SidechainOutput   SidechainTempo        leaves
    ▲            │
SidechainCore         │            uses SidechainOutput addresses (PortAddress, DMX.slots)
    ▲            │
SidechainControl      │
    ▲            ▼
SidechainEngine ◄─────┘            engine + config (Preferences embeds the Stream Deck keys)
    ▲
SidechainApp  ◄── LinkBridge       SwiftUI app, executable "Sidechain"
```

| Target | Depends on | Responsibility |
|---|---|---|
| `SidechainOutput` | Foundation | Open DMX + serial port, `OutputDriver` + registry, `PortAddress`, the Bluetooth light's protocol, `OutputActivity`, `LatestMailbox` |
| `SidechainTempo` | Foundation | `TempoSource`, `TempoSnapshot`, internal clock, downbeat alignment, tap tempo, `TempoSourceRegistry` |
| `SidechainCore` | SidechainOutput | Fixtures, patch, profiles, Varytec rig, scenes, choreography, scene programs and editing, custom scenes, sequencer, DMX composer, stage geometry |
| `SidechainControl` | SidechainCore | Stream Deck MK.2: HID reports, key edges, the key layout (`StreamDeckKeys`) and key faces |
| `SidechainEngine` | all of the above | `LightEngine` (30 Hz), `OutputGate` (output safety rules), `ShowSession` (show decisions behind the controls, tested with fakes), `ConfigStore`, `Preferences`, `ShowSettings`, `DefaultsKey` |
| `LinkBridge` | Ableton Link SDK | C API over Link's C++ session state |
| `SidechainApp` | everything, SwiftUI/AppKit | The macOS app: `Stage/`, `Editor/`, `Setup/`, `Live/`, `Services/`, `Theme/` |

Cross-module helpers that are not public API use Swift's `package` access level.

## Extension points

| Extend | Where | Format |
|---|---|---|
| Fixtures | `Profiles/*.json` | `FixtureProfile` JSON, no code ([guide](adding-a-fixture.md)) |
| Outputs | `OutputDriver` in `SidechainOutput` | Swift: conform, then `OutputDriverRegistry.register` |
| Tempo | `TempoSource` in `SidechainTempo` | Swift: conform, then `TempoSourceRegistry.register` |
| Scenes | `SceneProgram` / `CustomScene` | JSON, editable in-app |

### Output drivers

`OutputDriver` is the surface `LightEngine` uses: `driverID`, `isOpen`, `open`/`close`,
`target(patchUniverses:)`, `sendDMX` per universe, `openError`/`sendError` and `diagnosis` for
Setup. `reopenInterval`, `pollIfDue` and `forcePoll` (looking after the device, every frame) have
inert defaults in a protocol extension.

There is one driver, `OpenDMXDriver` (FTDI cables without a processor, over a POSIX serial port:
Sidechain makes the DMX512 frame itself, break included). The protocol stays so tests can put a
recording output in its place (`FakeOutput` in `Tests/SidechainTests/TestSupport.swift`).
`LightEngine(…, outputDrivers:, outputDriverID:)` builds its driver from a registry; unknown ids
get the cable. `useOutputDriver(_:registry:)` rebuilds it at runtime (another device or universe
was chosen) after disarming output. `OutputSettings` (in `Preferences`) stores the cable's
settings and builds the registry.

Drivers are only ever called from the engine's serial queue, and `sendDMX` must not block it.
`OpenDMXDriver` hands each frame to
its own serial writer queue (latest frame only, through `LatestMailbox`) and returns at once. A write error is
reported as `sendError` on the next frame, which closes the driver so the engine reopens it;
`close()` writes the last queued frame before closing the port, so the black frames sent on
disarm, sleep and quit reach the cable. An Open DMX cable has no memory, so `OpenDMXDriver`'s
writer also sends the last frame again when the engine has sent nothing for 38 ms, from the
first frame until `close()`: with output off the fixtures keep receiving black.

### Tempo sources

`TempoSource` is `capture()` + `setTempo` + `setStartStopSync`. `TempoSourceRegistry.builtIn`
holds the internal clock; the app registers Ableton Link (`LinkTempoSource`, which needs
`LinkBridge`). A beat source that follows the music is deliberately not a separate grid: its
beats are fed into the Link timeline (`followBeat`) so the lights, Ableton Live and other Link
peers share one grid.

"Listen" follows the music the Mac plays. `AudioTapListener` (SidechainApp, Core Audio process tap) hands
mono audio with its host time to `AudioBeatPipeline` on the tap's analysis queue. There
`AudioBeatAnalyzer` (SidechainTempo) finds tempo and beats, and `AudioBeatFollower` (SidechainTempo) decides
for each beat whether the Link timeline already agrees or has to be moved. Beats go to Link with
their own time (`LinkTempoSource.followBeat(bpm:beatInBar:atHostTime:)`, `ls_link_follow_beat_at`):
audio host time in seconds and Link's clock in microseconds are the same mach clock. The bass
energy the analyser hears reaches the engine as `setEnergyBoost`, added to the Energy fader before
smoothing.

### Controllers

The Elgato Stream Deck MK.2 is the one hardware controller. `SidechainControl` holds what can be
tested without it: the HID reports (`StreamDeckMK2`), key edges, the layout the user arranges
(`StreamDeckKeys`, saved in the preferences) and what each key shows (`StreamDeckFaces`).
`StreamDeckService` in the app talks to the device over IOKit HID and calls the same actions of
`AppModel` the screen and the keyboard use.

## Roadmap

Contributions welcome on any of these. Open an issue to coordinate before large work.

- [x] `OutputDriver` protocol and registry; one driver, the Open DMX cable
- [x] `TempoSource` registry (internal clock, Ableton Link)
- [ ] Audio onset as fallback
- [ ] Scene sharing: export/import a `.sidechain-scene` file, community scene gallery
- [ ] Larger rigs: more than three positions, multiple universes, pixel bars
- [ ] Signed and notarized releases, Homebrew cask

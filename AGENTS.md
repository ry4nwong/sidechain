# Notes for AI coding agents

Sidechain runs a DJ's lights from rekordbox 7.2.18 (a laser and an LED rope on an Open DMX cable, a
Bluetooth light, a Stream Deck). It began as a fork of RAYS by Manuel Gasparini and was called RAYS
until December 2026. [README.md](README.md) says what it does and what was removed from the original
project. This file is the rules for coding agents (Claude Code, Codex, Copilot…)
working in this repository.

## Build and test

```sh
make bootstrap   # once: Ableton Link submodule
make test        # must pass before every commit
make lint        # swift-format, on files you touched
make build       # dist/Sidechain.app (Scripts/build-app.sh; SIDECHAIN_ARCH=x86_64 for an Intel Mac)
```

The library modules build and test without hardware. `LinkBridgeTests` fail when Sidechain or another
Ableton Link app is open on the Mac: rerun the suite with it closed before calling that a failure.

## Layout

| Path | Rule |
|---|---|
| `Sources/Output`, `Sources/Tempo` | Foundation only. No imports of other Sidechain modules. |
| `Sources/Core` | Foundation + SidechainOutput. Pure, deterministic, fully unit-tested. |
| `Sources/Control`, `Sources/Engine` | No SwiftUI/AppKit. |
| `Sources/App` | The only place for SwiftUI, AppKit, Core Audio, CoreBluetooth and the Mach calls that read rekordbox. No test target: put logic in a library module and test it there. |
| `Profiles/*.json` | Data only. Validated by `CommunityProfilesTests`. |
| `Vendor/link` | Ableton Link submodule. Never edit. |
| `docs/plans/` | Working notes. Untracked: never commit anything in it. |

## Hard rules

- No behavior change without a test in `Tests/`.
- Saved user files (patch, scenes, laser looks and names, preferences) must keep decoding: add a compatibility test with an old JSON sample when you touch a `Codable` type. A removed option must load as a sensible default, never as an error.
- The name, manufacturer, mode and notes of a shipped fixture profile are hashed into the patch fingerprint: changing them un-confirms the user's light list and leaves the lights dark (see `FixtureProfile.fingerprinted`, `FingerprintRegressionTests`). Put new facts about a fixture where the fingerprint does not look (a profile's `laser` and `visual` maps).
- Never enable fixture strobe, macro, program or sound-to-light channels by default. Blackout always wins.
- The 30 Hz engine path must not block, allocate needlessly or touch UI.
- Library modules build with strict concurrency; any compiler warning from `Sources/` is a failure. No blanket `@unchecked Sendable` or `nonisolated(unsafe)`: document the owning queue or lock.
- English for identifiers, comments, docs and user-facing strings: the app is English only. Write user-facing text as `String(localized:)` or SwiftUI literals, like the code around it.
- rekordbox is only ever read. Never write to its memory, suspend it, launch it, re-sign it or write under `~/Library/Pioneer/` from code or from a task; `Scripts/resign-rekordbox.sh` is run by the user.
- Never commit build products (`dist/`, `dist-intel/`), `Research/`, `docs/plans/`, manuals, music, anything out of a rekordbox library, or third-party images.
- New third-party code or data: add it to `THIRD_PARTY_NOTICES.md` with its license.

## Git and GitHub

- Push and open pull requests only on `origin` (`ry4nwong/sidechain`). Never push to, or open a pull request against, `upstream`.
- GitHub checks are manual-only: run `make test` and lint locally before pushing. Do not push tags.
- No attribution lines in commits or pull requests.
- Merge only when the owner says so.

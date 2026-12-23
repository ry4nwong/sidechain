# Security model

Sidechain controls lights on a USB cable and a Bluetooth light. It does not talk to the Internet: no
telemetry, no update checks, no accounts. This page lists what Sidechain trusts, what it doesn't, and the code
that enforces each boundary. To report a problem, see [SECURITY.md](../SECURITY.md).

## Network input

The lights are not on the network: nothing Sidechain itself writes listens for packets.

- **Open DMX** only sends. Its serial port ignores incoming data.
- **Ableton Link** is the one part that uses the local network, to share a tempo with other Link
  apps. It is the official SDK (`Vendor/link`, a git submodule pinned to a commit).

## Files

- **Fixture profiles** are data only. They are decoded with
  `JSONDecoder` into fixed types, so a file can describe channels but never run code.
  `Patch.validate` and `DMXComposer` refuse a fixture whose footprint leaves the 512-slot
  universe; segments are clamped to 0–63. There is no channel kind for strobe, macro or program channels: profiles map them
  to `ignore`, which is always 0, and blackout zeroes every slot, constants included.
  `CommunityProfilesTests` validates every file in the repository on each pull request.
- **Saved files** live in `~/Library/Application Support/Sidechain/` and are written
  atomically. A damaged file is reported in the app and falls back to defaults; it never
  crashes the app.

## Administrator rights

The app never asks for an administrator password and runs nothing as root. (The original project
could add the address 192.168.0.20 to a network adapter for its Art-Net box; that went with
Art-Net. An address it added is not permanent: it is gone after a restart, or at once with
`sudo ifconfig enN inet 192.168.0.20 -alias`.)

## Reading rekordbox

The rekordbox beat source reads another program's memory. macOS allows that only when both sides
agree: the Sidechain app is signed with `com.apple.security.cs.debugger`
(`Scripts/entitlements/sidechain.entitlements`, in every build of the app), and the user has re-signed
their rekordbox with `get-task-allow` using `Scripts/resign-rekordbox.sh`. Sidechain never runs that
script, and it is the only part that needs administrator rights.

Sidechain only reads: it never writes to rekordbox's memory and never suspends it, and it opens
rekordbox only while rekordbox is the chosen beat source. It reads the master deck, and for each
deck the tempo, the playback position, the track's title and artist and the path of its analysis
files. The analysis files are parsed with a bounds check on every read
(`Tempo/RekordboxAnalysis.swift`), so a damaged file gives no beat grid instead of a crash.

A re-signed rekordbox can also be read by any other program that carries the debugger entitlement
or runs as root. What re-signing changes, and how to undo it, is in [rekordbox](rekordbox.md).

## Build and release

- CI runs on `pull_request`, never `pull_request_target`, with a read-only token, so code from
  a fork can't reach secrets or write to the repository.
- Every GitHub Action is pinned to a commit SHA, and checkouts don't keep the token
  (`persist-credentials: false`). Dependabot keeps the actions and the Ableton Link
  submodule up to date.
- The release workflow publishes a build provenance attestation for the zip.
- Release builds are signed with a Developer ID, with the hardened runtime, and notarized by Apple
  once the maintainer's signing secrets are set ([releasing](releasing.md)); earlier releases were
  signed ad hoc. Either way, check the SHA-256 and the attestation as shown in [SECURITY.md](../SECURITY.md).

# Security policy

## Reporting a vulnerability

Please **do not open a public issue, discussion or pull request** for a security problem.
Report it privately through
[GitHub private vulnerability reporting](https://github.com/ry4nwong/sidechain/security/advisories/new).
Only the maintainer sees the report.

Please include what you found, how to reproduce it (a JSON file, an analysis file or a few
steps), and the commit you built. You'll get a first answer within a week. We agree a
fix and a disclosure date together; you are credited in the advisory unless you prefer not to be.

## Supported versions

Only `main` receives security fixes. This fork publishes no release builds: the app is built from
source with `make build`.

## What is in scope

This is a desktop app that drives lights on a USB DMX cable and a Bluetooth light, and can read
rekordbox on the same Mac. Reports are most useful when they show that something crossing one of
these boundaries can do more than it should:

| Input | Comes from | What Sidechain must never do because of it |
|---|---|---|
| Ableton Link session | anyone on the LAN | crash or block the engine |
| Fixture profiles (JSON) | community pull requests, files users copy in | crash, write outside the fixture's DMX footprint, override blackout |
| Saved files (patch, scenes, preferences) | the user's own disk | crash on a damaged file |
| rekordbox's analysis files and memory | rekordbox on the same Mac | crash on damaged data, write to rekordbox, read anything but the decks' tempo, position and track |
| Bluetooth advertisements | any device in range | connect to a device the user did not choose |

See [docs/security.md](docs/security.md) for the threat model and the protections in place.

## What is not a vulnerability

- Ableton Link has no authentication by design: anyone on the same network can change the Link
  tempo. Run the show on a network you control.
- The rekordbox beat source needs a rekordbox that the user re-signed, which any other program with
  the debugger entitlement, or running as root, can then read as well. That is what the re-signing
  means; [docs/rekordbox.md](docs/rekordbox.md) says so before the user does it.

# The rekordbox beat source

**rekordbox** is a beat source, next to Listen. While rekordbox runs on the same Mac, Sidechain takes the
tempo, the beat, beat 1 of the bar and the part of the track (Breakdown, Build or Drop) from rekordbox
itself. It does not listen to the music.

It is experimental. It works with one version of rekordbox, and only after you
re-sign rekordbox once. Re-signing changes your copy of rekordbox: read
[What re-signing changes](#what-re-signing-changes) before you do it.

- [What you get](#what-you-get)
- [What you need](#what-you-need)
- [Set it up](#set-it-up)
- [What re-signing changes](#what-re-signing-changes)
- [Undo it](#undo-it)
- [What Sidechain reads](#what-sidechain-reads)
- [How a bar gets its part](#how-a-bar-gets-its-part)
- [Paused decks](#paused-decks)
- [Light timing](#light-timing)
- [What the status says](#what-the-status-says)
- [What it cannot do](#what-it-cannot-do)
- [Credits](#credits)

## What you get

- **Tempo and beat** of the deck that is master in rekordbox, pitch fader included.
- **Beat 1 of the bar**, from rekordbox's beat grid. With Listen you press **R** on the "one"; here the
  "one" comes from the grid.
- **The part of the track.** Sidechain names every bar of the track Breakdown, Build or Drop from the bass
  and the mids in it (see [How a bar gets its part](#how-a-bar-gets-its-part)). It knows this for the whole track
  ahead of time, so with **Auto** on the scene changes exactly on the bar.
- **Energy boost** follows the part: nothing in a Breakdown, half the amount you set in a Build, all of
  it in a Drop.

Setup shows what Sidechain reads, so you can check it by ear: the track, the bar, the beat, the part and
what comes next, such as *bar 49, beat 1 · Drop · Breakdown in 16 bars*. The **Track** card at the
top of the main window shows the same on the track's waveform: every bar in the colour of its part,
a line where the deck is playing, and how many bars are left until the next part.

The part picks a scene only while **Auto** is on, as with Listen: Breakdown, Build and Drop each start
the pad you chose for them in *Setup › Controller*. There are no thresholds here and no waiting: the
bar decides. Pressing a pad still turns Auto off and puts you in charge.

## What you need

- **rekordbox 7.2.18.** No other version works. rekordbox keeps things at other places in its memory in
  every version, and Sidechain only knows where 7.2.18 keeps them.
- **A Mac with Apple silicon or an Intel Mac,** on macOS 14 or later.
- **rekordbox and Sidechain on the same Mac.**
- **Sidechain built as an app** with `make build` (`Scripts/build-app.sh`), which makes `dist/Sidechain.app`.
  A copy started with `swift run` cannot read rekordbox: it lacks the permission the app is signed with.
- **rekordbox re-signed once** with `Scripts/resign-rekordbox.sh` (below).
- **Tracks analysed by rekordbox** (beat grid and waveform). rekordbox's phrase analysis is not needed
  and not used.

This was tried on one Mac. There, reading rekordbox needed no administrator password; that Mac's
account is in macOS's `_developer` group (the accounts allowed to debug programs). It has not been
tried with an account outside that group.

## Set it up

1. Build Sidechain: `make build` (after `make bootstrap`, the first time).
2. Quit rekordbox.
3. In Terminal, in the Sidechain folder, run:

   ```sh
   Scripts/resign-rekordbox.sh
   ```

   It refuses while rekordbox runs. It prints the permissions rekordbox will be signed with and the
   one command it will run as administrator, and asks before it changes anything. Then `sudo` asks for
   your Mac password. Signing takes about a minute, and the script checks the result.
4. Open rekordbox. macOS may warn about it or ask again for permissions, and rekordbox may ask you to
   sign in again (see below).
5. Open `dist/Sidechain.app`. In **Setup → Controller** set the **Beat source** to **rekordbox**.
6. Load a track on a deck and play it. The line under the choice says what Sidechain follows.
7. Turn on **AUTO** if the track should pick the scene.

You run the script again after a rekordbox update or reinstall. Sidechain never runs it for you.

## What re-signing changes

Some background. Every Mac app carries a signature: a seal from its maker that macOS checks, with a
list of permissions (macOS calls them entitlements). macOS lets one program read the memory of another
only when the program that is read carries the permission `get-task-allow` and the reader carries the
debugger permission. Sidechain's app is signed with the second one. rekordbox, as AlphaTheta ships it, does
not carry the first.

So the script signs rekordbox again. It reads the permissions rekordbox has, adds
`com.apple.security.get-task-allow`, and signs the app and every program inside it (such as rekordbox's
background agent) with that list. Apple's hardened runtime, a set of protections macOS applies to a
running app, stays on. Only AlphaTheta can sign as AlphaTheta, so the new signature is a local one with
no name on it ("ad hoc"). The script works only inside `/Applications/rekordbox 7/rekordbox.app`: your
library, your music and your settings are not touched.

What that means for your copy of rekordbox:

- **It is no longer the app AlphaTheta signed.** Apple's notarization (Apple's check of an app before
  its maker publishes it) belongs to the old signature and is gone. macOS can no longer tell that this
  copy comes from AlphaTheta, and Gatekeeper, the part of macOS that warns about apps from unknown
  makers, may show a warning when you open it.
- **macOS may ask again** for permissions you already gave rekordbox, and rekordbox may ask for your
  account sign-in again.
- **Other programs can read rekordbox too.** While rekordbox is re-signed, any program that carries the
  debugger permission, or that runs as root (with administrator rights), could read rekordbox's memory
  while it runs. A program that can do that can also change what is there. Sidechain only reads.
- **A rekordbox update undoes it.** The update brings AlphaTheta's signature back, and Sidechain says
  *re-sign needed*. An update also brings another version, which Sidechain cannot read anyway.
- **rekordbox's licence terms may not allow it.** Re-signing changes the installed app, and the terms
  you accepted may forbid modifying rekordbox. Sidechain cannot judge that for you. Read the terms; the
  decision is yours.

Sidechain's side of it: the app is signed with `com.apple.security.cs.debugger`
(`Scripts/entitlements/sidechain.entitlements`). That permission is in every build of the app, whether you
use this beat source or not. Sidechain uses it for rekordbox only, and only while rekordbox is the chosen
beat source.

## Undo it

Run rekordbox's installer again. It puts the app back as AlphaTheta signed it. Then choose another
beat source in Sidechain, such as Listen.

To see which state rekordbox is in:

```sh
codesign -dv "/Applications/rekordbox 7/rekordbox.app"
```

A re-signed rekordbox shows `Signature=adhoc`.

## What Sidechain reads

From rekordbox's memory, thirty times a second:

- which deck is the master;
- for decks 1 to 4: the tempo, the playback position, the track's title and artist, and where the
  track's analysis files are.

Nothing else. Sidechain never writes to rekordbox's memory and never pauses rekordbox. One reading took 12
millionths of a second when it was measured.

From the disk, in `~/Library/Pioneer/rekordbox/share/PIONEER/USBANLZ/`: the track's analysis files,
for the beat grid and the stored waveform. Sidechain only reads them.

The tempo and the beat go where they go with every beat source: to the lights and to the Ableton Link
session. The track's name and its waveform are shown in Setup and on the Track card. Nothing is sent
to the Internet.

## How a bar gets its part

rekordbox stores a waveform of every analysed track in three bands. The Track card draws all three.
To name the bars Sidechain takes two of them, the low band (the bass) and the mid band (the body of the sound: leads, the growl of a bass line, most of a
drum kit), and averages each over every bar of the beat grid. Then:

1. The bars with the most bass in the track set the scale for the bass, and the bars with the most
   mids set it for the mids. A bar is **heavy** when it has at least 70 % of that bass **and** at
   least 50 % of those mids. It is **light** when it is below 65 % of the bass **or** below 45 % of
   the mids.
2. A heavy stretch starts where three bars in a row are heavy. It ends where three bars in a row are
   light, so one or two thin bars inside a drop do not end it.
3. The fullest stretch of the track is a **Drop**, and so is every stretch at least 85 % as full. A
   lighter stretch is a lead-in and plays as **Build**.
4. Up to eight bars before every Drop are **Build**.
5. Everything else is **Breakdown**.

Both bands are needed because of fakeouts: for a few bars before a drop many tracks keep a low rumble
while everything else stops. With the bass alone those bars read as the drop. With the mids as well
they are Build, and the Drop starts where the full sound comes back.

Everything is compared with the rest of the same track, never with a fixed level. Checked against
drop times marked by ear on five tracks, it was within one bar on four and missed on one (see
[What it cannot do](#what-it-cannot-do)).

### Moving the two lines

The two shares in step 1 (70 % of the bass, 50 % of the mids) can be changed. In **Setup › Controller**,
under **Auto scenes**, the loaded track is drawn bar by bar: one row for the bass, one for the mids,
each bar coloured by what Sidechain will play for it, with a line across each row. Drag a line up and a bar
needs more of that band to count towards a Drop; the colours change at once, and so do the lights.

- A track whose build is so busy that the laser comes on too early: raise the line the build reaches
  and the drop does not reach (often the bass line).
- A drop that Sidechain misses: lower a line.

The lines are saved with your settings and apply to every track. **Reset lines** puts them back. A bar
stops counting 5 % below each line.

The other numbers are named constants in `Sources/Tempo/RekordboxSections.swift`. rekordbox's own phrase names (Intro, Up, Chorus…) are not used: they were wrong or of no use on
three of the five test tracks.

## Paused decks

When the master deck is paused, or nothing plays, the lights keep running at the last tempo.

If a Drop was playing, Auto steps down to Breakdown once the deck has stood still for a second, and
goes back to the bar's part when the deck plays again. Any other part keeps its scene.

## Light timing

**Light timing** in Setup moves the lights against the beat, up to 150 ms each way. It is the same
setting Listen uses. If the lights hit after the beat you hear, move it left; if they hit before it,
move it right. Whether the lights run early or late against the sound of your setup has not been
measured: set it by eye.

## What the status says

At the top of the Live window:

| Status | Meaning | What to do |
|---|---|---|
| **rekordbox · 145.0 BPM** | Sidechain follows the master deck. | |
| **rekordbox · paused** | The master deck stands still. The lights keep the last tempo. | |
| **rekordbox · not running** | rekordbox is not open on this Mac. | Open rekordbox. |
| **rekordbox · re-sign needed** | macOS does not let Sidechain read rekordbox. | Run `Scripts/resign-rekordbox.sh`, and use the app from `dist/`, not `swift run`. |
| **rekordbox · 7.3.0 not supported** | This rekordbox is not 7.2.18. | Use rekordbox 7.2.18, or another beat source. |
| **rekordbox · no track** | Nothing is loaded on the master deck. | Load a track. |
| **rekordbox · no analysis** | Sidechain did not find the track's analysis files. | Let rekordbox analyse the track, then load it again. |

Whenever Sidechain has nothing to follow, the lights run on at the last tempo and Auto leaves the scene as
it is. Sidechain does not switch to Listen by itself: choose Listen in Setup if you need it.

## What it cannot do

- **It hears nothing.** Sidechain follows the track's file, not the sound. A fader pulled down, a bass cut on
  the mixer, a filter or an effect is invisible to it: the lights play the Drop that is in the file.
  **Hold still when the music stops** belongs to Listen and does nothing here.
- **It follows the master deck only**, whichever of the four decks that is. What the other decks play
  during a mix is not seen. Decks 3 and 4 are read at the places rekordbox keeps them next to decks 1
  and 2, and worked on a four-channel controller.
- **A build as full as its drop reads as a Drop.** On one test track Sidechain starts the Drop at 0:53
  where the real one is at 1:19. There is no special rule for such tracks. A track with the same full
  sound from start to end reads as one long Drop.
- **A track must be analysed.** If you load a track before rekordbox has finished analysing it, Sidechain
  looks for its files by the track's title. If the status still reads *no analysis*, load the track
  again.
- **It trusts rekordbox's beat grid.** If the grid is off in rekordbox, the lights are off in the same
  way.
- **No automatic fallback to Listen** in this build.
- **Not measured yet:** how finely rekordbox updates the playback position, and what the tempo and the
  position do while you move the pitch fader. So how well the lights hold the beat during a pitch ride
  is not known yet.
- **Other rekordbox versions** are not supported yet.

## Credits

Where rekordbox 7.2.18 keeps these values in memory comes from the
[rkbx_link](https://github.com/grufkork/rkbx_link) project. The layout of the analysis files comes from
Deep Symmetry's [DJ Link Ecosystem Analysis](https://djl-analysis.deepsymmetry.org/). Sidechain includes no
code from either: see [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md).

Sidechain is not affiliated with AlphaTheta. rekordbox is their trademark.

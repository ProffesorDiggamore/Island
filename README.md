**A Dynamic Island for your Mac's notch — live album art and a real, 60 fps equalizer.**

<img src="Resources/icon-preview.png" width="128" alt="Island icon">

Island sits in the notch and stays out of the way. When music plays, the artwork appears on the left and an equalizer on the right that is driven by what your Mac is actually playing — not a looping animation. Hover to open a wide, short player with controls and a camera mirror.

## Features

| | |
|---|---|
| **Now playing** | Works with any app that reports to macOS Now Playing: Spotify, Music, Safari, Chrome, and more. |
| **Real equalizer** | A Core Audio process tap feeds a 1024-point FFT (~94 analyses/s), split into 6 log-spaced bands with per-band auto-gain. Bars are tinted from the album art and drawn at a locked 60 fps. |
| **Player** | Artwork, title, artist, scrubbable progress, previous / play-pause / next. Click the art to jump to the app playing. |
| **Mirror** | The camera button opens a live mirror in the island. The camera turns off the moment it closes. |
| **Stays put** | Lives in its own top-level window space, so three-finger swipes and Mission Control never move it. |
| **Settings** | Hover or click to open, haptics, equalizer color, how long the pill stays after pausing, camera options, launch at login. |

## Install

1. Open `Island.dmg` and drag **Island** onto **Applications**.
2. First launch: Island is signed but not notarized, so macOS may warn. Right-click Island → **Open** → **Open**.
3. Allow **System Audio Recording** when asked (it drives the equalizer) and **Camera** when you first use the mirror.

Requires macOS 14.2 or later on Apple silicon.

Settings: double-click Island in Applications while it's running, click the gear in the open island, or right-click the island.

## Build from source

Double-click `start.command`, or:

```bash
./build.sh            # build only
./build.sh --install  # build, install to /Applications, launch
./build.sh --dmg      # all of the above, plus Island.dmg
```

Only Apple's Command Line Tools are needed. No packages, no Xcode project.

## Privacy

Everything runs on your Mac. Audio is analyzed live in memory to draw the bars and is never recorded, stored, or sent anywhere. Island makes no network requests.

## How it works

| Piece | File |
|---|---|
| Now playing | `Adapter/MediaRemoteAdapter.m` runs inside `/usr/bin/perl` (Apple-signed), which MediaRemote still trusts on macOS 15.4+. It streams JSON lines to the app and takes commands on stdin. |
| Spectrum | `Sources/AudioSpectrum.swift`: process tap → private aggregate device → lock-free FFT. The tap exists only while music is playing and visible. |
| Equalizer view | `Sources/Equalizer.swift`: six `CALayer`s driven by the view's own display link. No SwiftUI work per frame. |
| Island | `Sources/Views.swift`, `Sources/AppDelegate.swift`: notch-shaped panel, hover tracking, motion system. |
| Pinned space | `Sources/PinnedSpace.swift`: private SkyLight calls, resolved at runtime, with a fallback to normal behavior if missing. |

## Things that will bite you

- **Don't build inside `~/Documents`.** iCloud adds file metadata mid-build and breaks codesign. `build.sh` compiles in `~/Library/Caches/com.whoslandon.island`.
- **Ad-hoc signing re-asks for permissions every build.** `build.sh` signs with your Apple Development identity when one exists so the audio and camera grants stick.
- **The bundle ID `com.whoslandon.island` is permanent.** Permissions are tied to it.
- **Content must be laid out at its final size.** If it's laid out at the animating size, text re-truncates every frame. Shrinking springs are critically damped, or the island dips smaller than the hardware notch. See the motion notes in `Sources/Views.swift`.
- **MediaRemote and SkyLight are private.** A future macOS can change them. Both fail soft.
- `ISLAND_DEBUG=1` logs band levels to stderr. `ISLAND_PREVIEW=expanded` launches with the island held open for screenshots.

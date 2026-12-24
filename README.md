<h1 align="center">NFS PS1 for iPad and iPhone</h1>

<p align="center">
  <strong>Need for Speed: High Stakes on your iPad and iPhone, running natively.</strong><br>
  The PS1 game's code is recompiled ahead of time into native Apple Silicon code. Not an emulator.
</p>

<p align="center">
  <a href="#install">Install</a> ·
  <a href="#add-your-game">Add your game</a> ·
  <a href="#playing">Playing</a> ·
  <a href="#status">Status</a> ·
  <a href="#performance">Performance</a> ·
  <a href="#build-it-yourself">Build it yourself</a>
</p>

## What is this?

The PS1 game's code is recompiled ahead of time into native ARM code, so it runs as a normal app. The console's graphics, sound and CD drive come from PCSX-ReARMed's open source parts. No BIOS needed.

- **Works now:** Need for Speed: High Stakes (USA, `SLUS-00826`)
- **New, races at full speed on iPad in short tests:** The Need for Speed, Need for Speed II, Need for Speed III: Hot Pursuit (Europe) and Porsche Unleashed (USA). Nobody has played them all the way through yet
- **Not yet:** Road Challenge (the Europe High Stakes)
- **Game files are not included.** You choose your own copy of the game in the app. The app copies what it needs from it

## Install

1. Download `NFS-PS1-Recomps.ipa` from the [Releases](https://github.com/username-promised-to-me-3000-years-ago/NFS-PS1-AppleSilicon/releases) page
2. Install it with [SideStore](https://sidestore.io), [AltStore](https://altstore.io) or [Sideloadly](https://sideloadly.io)
   - With a free Apple ID you must refresh the app every 7 days. The tool does this for you
3. Open **NFS PS1** and [add your game](#add-your-game)

You need iPadOS or iOS 16 or newer. The app needs no special permissions, so a free Apple ID works.

## Add your game

You need your own copy of Need for Speed: High Stakes (USA, `SLUS-00826`), as a `.cue` file with all its `.bin` files in one folder.

1. Put the folder on the device first. Use the Files app, or Finder → your device → Files
2. In the app, tap **Import disc folder** and pick the folder that holds the `.cue`. Tap **Open**
3. The app checks every track and copies the disc into the app. Then the game starts

A folder you put in **On My iPad (or iPhone) → NFS PS1** also shows up as an import button.

Your own files aren't changed. After this the app doesn't need them, so you can delete them.

- **Wrong disc?** It's probably a different region. Only the USA release works for now

## Playing

- Connect a controller: MFi, Xbox, DualShock 4 and DualSense should all work
- Touch controls show up when no controller is connected. Pick the layout (PlayStation, Xbox or Racing) in the settings
- **iPhone:** turn it to portrait to put the game at the top and the full controller below it
- **In-game menu:** tap MENU on the touch controls. It pauses the game
- **Settings** are in the library and in the in-game menu:
  - **Render:** 2× (default), 1× (original), 3× or 4×. 3× and 4× need GPU drawing. MetalFX Temporal always uses 2×
  - **MetalFX:** Off, Spatial or Temporal. The choices depend on your device
  - **Output:** Full screen, 2× (480p), 3× (720p) or 4× (960p)
  - **Performance stats:** shows the frame rate in the top-left corner
- The game runs at its own speed, as on the PS1. There is no frame rate setting
- Memory card saves are kept inside the app. Deleting the app deletes them

## Status

Checked on 23 December 2026. Every PS1 Need for Speed game, oldest first, with each region it came out in. Disc codes are as printed on the case, from Redump's disc list (libretro database copy, November 2026). "(ours)" marks the disc the port is built from. Each disc code needs its own build, so every other code is not tested yet.

| Year | Game | Region | Disc code | Status |
| --- | --- | --- | --- | --- |
| 1996 | The Need for Speed | Europe and Australia | `SLES-00223` (ours) | Races: 50 fps on iPad |
|  |  | USA | `SLUS-00204` | Not tested (no disc) |
|  |  | Japan, as Over Drivin' DX | `SLPS-00327` | Not tested (no disc) |
| 1997 | Need for Speed II | Europe | `SLES-00658` (ours) | Races: 50 fps on iPad |
|  |  | USA | `SLUS-00276` | Not tested (no disc) |
|  |  | Japan, as Over Drivin' II | `SLPS-00895` | Not tested (no disc) |
| 1998 | Need for Speed III: Hot Pursuit | Europe | `SLES-01154` (ours) | Races: 50 fps on iPad |
|  |  | USA | `SLUS-00620` | Not tested (no disc) |
|  |  | Japan, as Over Drivin' III | `SLPS-01593` | Not tested (no disc) |
| 1999 | High Stakes | USA | `SLUS-00826` (ours) | Playable: 60 fps on iPad |
|  |  | Australia | `SLES-01876` | Not tested (no disc) |
|  |  | Europe, as Road Challenge | `SLES-01788`, `SLES-01789`, `SLES-01790` | Not tested (no disc) |
|  |  | Japan, as Over Drivin' IV | `SLPS-02099` | Not tested (no disc) |
| 2000 | Porsche Unleashed | USA | `SLUS-01104` (ours) | Races: 60 fps on iPad |
|  |  | Europe, as Porsche 2000 | `SLES-02689`, `SLES-02700` | Not tested (no disc) |

Our discs:

- **The Need for Speed** (`SLES-00223`): races, saves and finds its save after a restart in a Mac test (23 Dec 2026). Steady 50 fps in a short race on iPad Pro M4 (23 Dec 2026). Gas is Square, and the car starts in neutral: press R1 for first gear
- **Need for Speed II** (`SLES-00658`): races, saves and finds its save after a restart in a Mac test (23 Dec 2026). Steady 50 fps in a short race on iPad Pro M4 (23 Dec 2026)
- **Need for Speed III** (`SLES-01154`): races, saves and finds its save after a restart in a Mac test (23 Dec 2026). Steady 50 fps in a short race on iPad Pro M4 (23 Dec 2026)
- **High Stakes** (`SLUS-00826`): playable. Steady 60 fps in a race on iPad Pro M4 (22 Dec 2026)
- **Porsche Unleashed** (`SLUS-01104`): races, saves and finds its save after a restart in a Mac test (23 Dec 2026). Steady 60 fps in a short race on iPad Pro M4 (23 Dec 2026)
- **Missing discs:** none. Every game has one disc
- **Not listed:** Need for Speed: V-Rally and V-Rally 2 (rally games sold under the Need for Speed name in the USA), and Over Drivin' Skyline Memorial (a Japan-only Nissan version of the first game)

Known issues:

- Only the USA High Stakes disc works. Road Challenge and other regions need their own build
- Europe discs run at 50 Hz, so 50 fps is their top speed

## Performance

| Game | Device | Render | MetalFX | Average fps |
| --- | --- | --- | --- | --- |
| High Stakes | iPad Pro M4 | 1× (320×240) | Off | 60.0 |
| High Stakes | iPad Pro M4 | 2× (640×480) | Off | 60.0 |
| High Stakes | iPad Pro M4 | 2× (640×480) | Spatial | 60.0 |
| The Need for Speed | iPad Pro M4 | 2× (640×480) | Spatial | 50.0 |
| Need for Speed II | iPad Pro M4 | 2× (640×480) | Spatial | 50.0 |
| Need for Speed III | iPad Pro M4 | 2× (640×480) | Spatial | 50.0 |
| Porsche Unleashed | iPad Pro M4 | 2× (640×480) | Spatial | 60.0 |
| High Stakes | iPhone 16 Pro | 1× (320×240) | Off | 60.0 |
| High Stakes | iPhone 16 Pro | 2× (640×480) | Off | 60.0 |
| High Stakes | iPhone 16 Pro | 2× (640×480) | Spatial | 60.0 |

The High Stakes iPad rows were measured on 2 December 2026 with the release build, over 120 seconds of a race each, with no skipped frames and no sound gaps. The game itself draws a new picture on about 50 of every 60 frames. The device was cool.

The rows for the other four games come from 50 to 60 second runs on 23 December 2026 (Need for Speed II on build 16, the rest on build 17). Each dropped at most one frame and had no sound gaps.

The iPhone rows come from earlier builds: 1× on build 6 (21 November 2026), 2× on build 8 (23 November). Neither had sound gaps. The 1× run skipped 4 frames in 45 seconds. The phone stayed cool.

## Build it yourself

See [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

## Legal

Our code is under the MIT licence: see [LICENSE](LICENSE). The app is built with PCSX-ReARMed, which is under the GPL (version 2 or later), so a built app is covered by the GPL as a whole.

This project has no connection to Electronic Arts or Sony. It contains no game data and no BIOS. You need your own copy of the game. Third-party licenses are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

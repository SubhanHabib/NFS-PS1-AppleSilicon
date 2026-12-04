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
- **Not yet:** Road Challenge (Europe) and the other PS1 games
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
  - **Render:** 2× (sharper 3D, default) or 1× (original)
  - **MetalFX:** Off, Spatial or Temporal. The choices depend on your device
  - **Output:** Full screen, 2× (480p), 3× (720p) or 4× (960p)
  - **Performance stats:** shows the frame rate in the top-left corner
- The game runs at its own speed, as on the PS1. There is no frame rate setting
- Memory card saves are kept inside the app. Deleting the app deletes them

## Status

| Game | Status |
| --- | --- |
| High Stakes (USA) | Playable |

Known issues:

- Only the USA disc works. Road Challenge and other regions need their own build

## Performance

| Game | Device | Render | MetalFX | Average fps |
| --- | --- | --- | --- | --- |
| High Stakes | iPad Pro M4 | 1× (320×240) | Off | 60.0 |
| High Stakes | iPad Pro M4 | 2× (640×480) | Off | 60.0 |
| High Stakes | iPad Pro M4 | 2× (640×480) | Spatial | 60.0 |
| High Stakes | iPhone 16 Pro | 1× (320×240) | Off | 60.0 |
| High Stakes | iPhone 16 Pro | 2× (640×480) | Off | 60.0 |
| High Stakes | iPhone 16 Pro | 2× (640×480) | Spatial | 60.0 |

Measured on 2 December 2026 with the release build, over 120 seconds of a race each, with no skipped frames and no sound gaps. The game itself draws a new picture on about 50 of every 60 frames. The device was cool.

The iPhone rows come from earlier builds: 1× on build 6 (21 November 2026), 2× on build 8 (23 November). Neither had sound gaps. The 1× run skipped 4 frames in 45 seconds. The phone stayed cool.

## Build it yourself

See [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

## Legal

This project has no connection to Electronic Arts or Sony. It contains no game data and no BIOS. You need your own copy of the game. Third-party licenses are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

<h1 align="center">NFS PS1 for iPad and iPhone</h1>

<p align="center">
  <strong>Need for Speed: High Stakes on your iPad and iPhone, running natively.</strong><br>
  The PS1 game's code is recompiled ahead of time into native Apple Silicon code. Not an emulator.
</p>

<p align="center">
  <a href="#pictures">Pictures</a> ·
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
- **Planned:** Apple TV 4K (2022 model and newer). Not built yet
- **Game files are not included.** You choose your own copy of the game in the app. The app copies what it needs from it

## Pictures

| | iPhone | iPad |
| --- | --- | --- |
| Game library | <img src="docs/pictures/ps1-menu-iphone-sideways.jpg" alt="PS1 game library on iPhone" width="400"> | <img src="docs/pictures/ps1-menu-ipad-sideways.jpg" alt="PS1 game library on iPad" width="400"> |
| Menu during a game | <img src="docs/pictures/ps1-pause-iphone-sideways.jpg" alt="PS1 menu during a game on iPhone" width="400"> | <img src="docs/pictures/ps1-pause-ipad-sideways.jpg" alt="PS1 menu during a game on iPad" width="400"> |
| In a game, Racing touch controls | <img src="docs/pictures/racing-iphone-sideways.jpg" alt="Racing touch controls over a race track on iPhone" width="400"> | <img src="docs/pictures/racing-ipad-sideways.jpg" alt="Racing touch controls over a race track on iPad" width="400"> |

On an iPhone held upright the game sits at the top and the full controller below it:

<img src="docs/pictures/playstation-iphone-upright.jpg" alt="PlayStation touch controls on iPhone, upright" width="200">

The menus and touch controls are drawn on a Mac by the app's own code. The device frames are drawings. A photo stands in for the game and the game names are made up, so no game art is shown. Photo: "Curving asphalt race track" by Thomas De Giorgio on [Unsplash](https://unsplash.com/photos/5nEhKSKhnR0).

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

Checked on 25 December 2026. Every PS1 Need for Speed game, oldest first, with each region it came out in. Disc codes are as printed on the case, from Redump's disc list (libretro database copy, November 2026). "(ours)" marks the disc the port is built from. Each disc code needs its own build, so every other code is not tested yet. The fps here is new pictures per second in a race, measured on an iPad Pro M4 at 2×. Every game runs at its full speed.

| Year | Game | Region | Disc code | Status |
| --- | --- | --- | --- | --- |
| 1996 | The Need for Speed | Europe and Australia | `SLES-00223` (ours) | Races: 33 fps on iPad |
|  |  | USA | `SLUS-00204` | Not tested (no disc) |
|  |  | Japan, as Over Drivin' DX | `SLPS-00327` | Not tested (no disc) |
| 1997 | Need for Speed II | Europe | `SLES-00658` (ours) | Races: 46 fps on iPad |
|  |  | USA | `SLUS-00276` | Not tested (no disc) |
|  |  | Japan, as Over Drivin' II | `SLPS-00895` | Not tested (no disc) |
| 1998 | Need for Speed III: Hot Pursuit | Europe | `SLES-01154` (ours) | Races: 50 fps on iPad |
|  |  | USA | `SLUS-00620` | Not tested (no disc) |
|  |  | Japan, as Over Drivin' III | `SLPS-01593` | Not tested (no disc) |
| 1999 | High Stakes | USA | `SLUS-00826` (ours) | Playable: 60 fps on iPad |
|  |  | Australia | `SLES-01876` | Not tested (no disc) |
|  |  | Europe, as Road Challenge | `SLES-01788`, `SLES-01789`, `SLES-01790` | Not tested (no disc) |
|  |  | Japan, as Over Drivin' IV | `SLPS-02099` | Not tested (no disc) |
| 2000 | Porsche Unleashed | USA | `SLUS-01104` (ours) | Races: 31 fps on iPad |
|  |  | Europe, as Porsche 2000 | `SLES-02689`, `SLES-02700` | Not tested (no disc) |

Our discs:

- **The Need for Speed** (`SLES-00223`): races, saves and finds its save after a restart in a Mac test (23 Dec 2026). 33 fps on iPad Pro M4, which is the game's own rate (24 Dec 2026). Gas is Square, and the car starts in neutral: press R1 for first gear
- **Need for Speed II** (`SLES-00658`): races, saves and finds its save after a restart in a Mac test (23 Dec 2026). 46 fps in a split-screen race on iPad Pro M4 (25 Dec 2026)
- **Need for Speed III** (`SLES-01154`): races, saves and finds its save after a restart in a Mac test (23 Dec 2026). Steady 50 fps in a short race on iPad Pro M4 (24 Dec 2026)
- **High Stakes** (`SLUS-00826`): playable. Steady 60 fps in a race on iPad Pro M4 (24 Dec 2026)
- **Porsche Unleashed** (`SLUS-01104`): races, saves and finds its save after a restart in a Mac test (23 Dec 2026). 31 fps on iPad Pro M4, which is the game's own rate (24 Dec 2026)
- **Missing discs:** none. Every game has one disc
- **Not listed:** Need for Speed: V-Rally and V-Rally 2 (rally games sold under the Need for Speed name in the USA), and Over Drivin' Skyline Memorial (a Japan-only Nissan version of the first game)

Known issues:

- Only the USA High Stakes disc works. Road Challenge and other regions need their own build
- Europe discs run at 50 Hz, so 50 fps is their top speed

## Performance

New pictures a second in a race, with MetalFX Spatial. Every game runs at its full game speed: 60 for a USA disc, 50 for a Europe disc.

| Game | iPad Pro M4 | iPhone 16 Pro | Why this number |
| --- | --- | --- | --- |
| High Stakes (USA) | 60 at 2×, 3× and 4× | Full speed, count not logged | Full speed |
| Need for Speed III (Europe) | 50 at 2×, 3× and 4× | 50 at 2× | Full speed for a Europe disc |
| Need for Speed II (Europe) | 46 at 2× and 4× | Not tested | Two-player split screen draws less often |
| The Need for Speed (Europe) | 33 at 2× and 4× | Not tested | The game's own rate |
| Porsche Unleashed (USA) | 31 at 2× and 4× | Not tested | The game's own rate |

- The render size doesn't change the numbers: the iPad draws a picture in 6 to 7 milliseconds at 2×, 3× and 4×, and has 16 to 20
- The Need for Speed and Porsche Unleashed draw fewer new pictures by design. A faster PS1 chip makes Porsche Unleashed run too fast, so it stays at the real speed
- iPad: build 21, 24 and 25 December 2026. iPhone: build 19, 24 December 2026. Neither device got hot
- In the owner's own iPhone test with build 21 (26 December 2026), two of the games held 50 at 4×. Which two was not written down

## Build it yourself

See [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

## Legal

Our code is under the MIT licence: see [LICENSE](LICENSE). The app is built with PCSX-ReARMed, which is under the GPL (version 2 or later), so a built app is covered by the GPL as a whole.

This project has no connection to Electronic Arts or Sony. It contains no game data and no BIOS. You need your own copy of the game. Third-party licenses are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

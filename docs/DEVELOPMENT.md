# NFS PS1 for Apple Silicon

A local iPhone, iPad and macOS disc launcher. The device build contains ahead-of-time ARM64 code for US High Stakes (SLUS-00826), four more retail games that have not been run yet (see the compatibility inventory) and two original test games, Vector Run and Signal Grid. The console hardware and Apple launcher are shared. Players provide the discs. The macOS and device apps use bundle ID `org.nfsrecomp.ps1`.

## Play

Sign the private unsigned IPA with your sideloading tool, then open **NFS PS1**. In **Import disc folder**, open the enclosing folder of your CUE and every referenced BIN. Tap **Open** to confirm. The app verifies the boot executable and all track bytes, stores the disc in Application Support, and starts the game. Folders already in **On My iPhone/iPad → NFS PS1** also appear as import buttons. After a successful import, you can remove your source copy from Files. Tap **Menu → Library** to leave a game or switch titles. **Return to game** resumes play. Select **Game Options → Memory Card** to save or load in High Stakes.

In landscape, the on-screen controls use the NFSPS3Recomp layout. The D-pad is on the left, the four face buttons are on the lower right, and L1/L2, Select, Start and R2/R1 run across the top. Drag in an open area on either side to use that floating stick. L3 and R3 sit beside the sticks. You can steer and hold Cross together. A connected extended gamepad hides the landscape overlay except for Menu. Simulator shows the pad by default. Set `TOUCH_PAD=1` or `0` in a launch environment to force or hide the controls.

Rotate an iPhone to portrait during play to put the 4:3 game in the upper half and the full controller in the lower half. On iPhone Duo, open the device partway with its hinge running horizontally. The picture ends above the hinge and the controller begins below it. Both analog sticks, the D-pad, face and shoulder buttons, L3/R3, Select, Start and Menu are available in the lower panel.

On Mac open the ARM64 app and use a controller or the keyboard. Arrow keys steer and navigate, X is Cross, Z is Square, C is Circle, V is Triangle, Return is Start and Space is Select. Q/W map to L1/R1 and A/S to L2/R2. The Mac binary is locally ad-hoc signed.

## MetalFX Temporal

While playing, open **Menu → Enable MetalFX Temporal (2×)**. Select **Use original pixels** in the same menu to switch back. The player remembers your choice across launches. The original display is the default. The controls and menus draw at display resolution in either mode.

During a supported 320 × 240 race, the software GPU rasterizes a 640 × 480 image. The player feeds alternating subpixel samples to Apple's temporal scaler and presents its 640 × 480 output at the original 4:3 aspect ratio. It estimates motion from successive scanouts. The PS1 supplies a composited image, so the scaler uses a flat depth input. Uncertain matches feed a reactive mask on supported OS versions. Newly revealed scenery and moving HUD edges can show trails. Video modes without the enhanced sample grid use centered samples. Unsupported GPUs and the iOS simulator use original pixels.

The controller and portrait/Duo layout come from the sibling `PSTouch-iOS` Swift package.

## Metal drawing

The library's **Drawing** setting picks Metal (default) or the NEON software GPU before the game starts. Without the app, `NFS_PS1_GPU=metal` or `neon` picks one, and `NFS_PS1_GPU=compare` draws with NEON and checks each frame against Metal (`NFS_PS1_METAL_SCALE=1` for native size, `NFS_PS1_COMPARE_CSV`, `NFS_PS1_COMPARE_DIR`, `NFS_PS1_COMPARE_FROM`, `NFS_PS1_COMPARE_CMDS=first:count`). At 2× the Metal screen is shown one frame late, so the emulation thread never waits for the GPU. `NFS_PS1_METAL_SYNC_MS=1…8` shows a screen at once when the GPU finishes it within that many milliseconds. It is off by default and not yet measured on a device. `tools/bench.py` runs the recorded race on the Mac.

## Maintainer build

Tested on Apple Silicon with Xcode 27.2 (27B52), XcodeGen 2.46, Python 3 and Homebrew LLVM 23.1. Xcode supplies the Apple compiler, SDKs and code-signing tools. LLVM supplies llvm-mc and llvm-objcopy for the original MIPS programs. Point LLVM_BIN at the appropriate LLVM bin directory if it differs from the default. An initial checkout requires access to the pinned dependency repositories. Run the following from this source checkout. Use a fresh private work directory for a clean reference recording.

```sh
cd nfs-ps1-recomp
private_dir=../PS1-private
disc_dir='/path/to/Need for Speed - High Stakes (USA)'
games_dir='/path/to/the other four disc folders'
output_dir=../Builds/PS1
mkdir -p "$private_dir" "$output_dir"
python3 tools/record.py "$private_dir" "$disc_dir"
python3 tools/build_core.py "$private_dir" --disc "$disc_dir" --disc "$games_dir/The Need for Speed (Europe)" --disc "$games_dir/Need for Speed II (Europe)" --disc "$games_dir/Need for Speed III (Europe)" --disc "$games_dir/Porsche Unleashed (USA)" --prepare --sdk macosx
python3 tools/build_core.py "$private_dir" --sdk iphonesimulator
python3 tools/build_core.py "$private_dir" --sdk iphoneos
for sdk in macosx iphonesimulator iphoneos; do
    python3 tools/package.py "$private_dir" --sdk "$sdk" --output "$output_dir"
done
python3 tools/sizes.py "$private_dir" "$output_dir/size-breakdown.json"
```

The device archive is NFS-PS1-unsigned.ipa. NFSPS1.app is the native Mac product. The simulator bundle lives under Derived/Build/Products/Release-iphonesimulator in the private work directory. Install that bundle on a booted simulator with `xcrun simctl install SIMULATOR_UDID "$private_dir/Derived/Build/Products/Release-iphonesimulator/NFSPS1.app"`. Device signing takes place during sideloading. No compilation takes place on a player's phone.

## How the build works

For High Stakes, the generator reads the owner's validated executable and overlays, applies the pinned High Stakes function maps and records relocated instructions in a development-only reference run. Other retail games need no recording. `tools/retail.py` lists the code files on each disc with their load addresses, and `tools/sweep.py` finds the instructions in them and in the HLE BIOS. Run `python3 tools/iso.py DISC_FOLDER` to list the code files on a new disc. Recordings in `trace/<title>/sites*` of the private directory are added when present.

The generator emits C routines with fixed guest operands and an address/word registry for each revision. Clang compiles those into ARM64 code. The loader selects the module by the boot name and SHA-256 fingerprints for the boot file and normalized disc layout. That layout includes track order, gaps, indexes, modes and the digest of each referenced file. CUE and BIN basenames can change together. The currently verified representations are complete CUE/BIN sets.

The shared runtime uses PCSX-ReARMed's open HLE, GTE, DMA, GPU, SPU, CD, pad and serial memory-card implementations. Generated native calls also handle the delay slot. A jump in a branch's delay slot follows the core's own rules for such pairs. Unknown PC/word pairs stop execution and report the revision, overlay context and PC. Tracing, save states used during development and acceptance controls belong to the developer tools. The shipped player writes a separate card directory per revision.

The launcher, original test programs, generator, fingerprints and icon belong in the source checkout. Build output, ROM images, boot executables, trace files, generated native routines, recordings and imported saves belong in the separate private directory. Keep the deliverable local. See THIRD_PARTY_NOTICES.md for the upstream inputs.

## Compatibility inventory

| PS1 release family | Current input |
| --- | --- |
| Road & Track Presents: The Need for Speed | Europe SLES-00223 supplied. Code converted, not yet run. A PAL game, so 50 fps |
| Need for Speed II | Europe SLES-00658 supplied. Code converted, not yet run. A PAL game, so 50 fps |
| Need for Speed III: Hot Pursuit | Europe SLES-01154 supplied. Code converted, not yet run. A PAL game, so 50 fps |
| Need for Speed: High Stakes / Road Challenge | US SLUS-00826 supplied. Regional Road Challenge revisions need their own executable and disc verification |
| Need for Speed: Porsche Unleashed / Porsche 2000 | US SLUS-01104 supplied. Code converted, not yet run |
| Need for Speed: V-Rally | Awaiting the North American NFS-branded PS1 disc |
| Need for Speed: V-Rally 2 | Awaiting the North American NFS-branded PS1 disc |
| Nissan Presents: Over Drivin' Skyline Memorial | Awaiting the Japanese PS1 disc |

Vector Run and Signal Grid are original mixed-mode test discs. Both use the same guest load address. Generate them with `python3 tools/homebrew.py "$private_dir/fixtures"`. The private build report records observed results and sizes for each linked revision.

## Verification commands

The probe uses the same Swift parser as the app. The simulator acceptance driver supplies pad input and records the rendered pixels and short samples from the output audio queue. Run the race on an empty in-game card, then run the load test using that same simulator and installation. The final memory-card screen displays the game's load confirmation.

```sh
xcrun swiftc -O apple/Disc.swift tools/probe/main.swift -o "$private_dir/probe"
python3 tests/media.py "$private_dir"
swift test --package-path ../PSTouch-iOS
python3 tools/simulator.py SIMULATOR_UDID race
python3 tools/simulator.py SIMULATOR_UDID load
```

On a MetalFX-capable Mac, test motion direction, scene-cut recovery, sample phase and non-enhanced input against the packaged shader library.

```sh
xcrun swiftc -target arm64-apple-macos13 -O apple/VideoFrame.swift apple/TemporalUpscaler.swift tests/temporal/main.swift -o "$private_dir/test-temporal"
MTL_DEBUG_LAYER=1 "$private_dir/test-temporal" "$output_dir/NFSPS1.app/Contents/Resources/default.metallib"
```

Generated originals use a 320 × 240 framebuffer. Cross applies throttle, left/right steer, and Start writes the current state to the card. High Stakes controls follow the in-game controller settings. Simulator evidence capture and automated steering are compiled out of the physical-device and Mac apps.

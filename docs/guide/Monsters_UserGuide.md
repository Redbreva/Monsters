---
title: Monsters
subtitle: Space Panic Edition for macOS, version 2.3
cover: ../10_title_micro.png
cover_alt: The BBC Micro title page
palette: 37474F 5F7D8C ECEFF1
---
A native macOS reworking of Acornsoft’s BBC Micro classic Monsters, the home-micro take on the Space Panic arcade game, built in Swift with AppKit, Metal, AVFoundation, GameController and CoreHaptics — zero external dependencies.

You dig holes in the girders of an orbital mining station, lure the monsters into them, then fill the holes to knock the monsters down to the floor below. The game is played in a fixed 4:3 picture over a strip of twelve red BBC Micro function keys, in the **Hi-Res** picture or as a crisp 8-bit **BBC Micro** picture.

# Gallery

| ![Title page (Hi-Res)](../00_title.png) | ![BBC Micro title page](../10_title_micro.png) |
|---|---|
| ![Level 1 — Acorn Cyan Steel](../02_level1.png) | ![Level 3 on the BBC Micro](../11_micro.png) |
| ![Level 2 — Emerald Foundry](../03_level2_emerald.png) | ![Level 4 — Amber Scaffolding](../04_level4_amber.png) |

# The screen

The game fills a fixed 4:3 picture (1024 × 768) with a strip of twelve red BBC function keys under it. The window is 1024 × 832 and keeps its shape when you resize it or go full screen, with black bars round it.

- **The score line** runs along the top of the picture: **SCORE**, **HIGH** and **LEVEL**.
- **Along the bottom** are your spare miners (on the left), the level's name (Acorn Cyan Steel, Emerald Foundry, Crimson Reactor and so on), the monsters left (**HOSTILES**) and the **OXYGEN** gauge.
- **The play field** fills the picture: six floors of girders, 30 columns wide, joined by ladders. Each of the six levels has its own ladder layout.
- **The function-key strip** shows what each key does now. Press the key on the keyboard or click it on the strip. A key that can't be used is dimmed; a key that is on (the page you are looking at, PLAYING, PAUSE, HI-RES) is blue.
- **The mouse pointer** always stays visible, and a click never starts a game.

# The title page

The title page shows the MONSTERS logo over the girders, **PRESS SPACE OR F1 TO PLAY** and the top three scores. Press **Space**, **Return** or **F1** to play. **F5** shows the whole high-score table, **F6** the controls and **F7** how the monsters are scored; press the key again or **Esc** to close the page.

In the BBC Micro picture the title is a period one: a blocky MONSTERS built from 8 × 8 character cells in MODE 2 colours, with the page's text in the BBC font.

![The Scoring page (F7)](../09_scoring.png)

# Pausing

**F2**, **Esc** or **P** pauses the game and shows a plain **PAUSED** screen with your current control status (including battery percentage when a controller is connected). **F2**, **Esc** or **F1** (**RESUME**) carries on; **F11** (**END GAME / TITLE**) ends the current game and returns to the title page. You can also use the macOS **Game** menu (**Pause / Resume (F2)** and **End Current Game (F11)**), and change the control with **F8** while paused.

# Playing

- **Digging**: a hole is always the same width, and each shovelful takes it one stage deeper (four stages to a full hole). The first shovelful lands at once. You dig in front of you; with a ladder in front of you, you dig behind you. Where you can't dig you hear a dull clunk. The bottom floor is solid.
- **Filling**: each fill puts the hole back a stage. Fill a hole with a monster in it to drop the monster through.
- **The monsters**:
  - **Red Chomper**: killed by a 1-floor drop (100 points a floor).
  - **Green Brute Boss**: survives a 1-floor drop (stunned); needs a **2-floor** drop through holes in line (200 points a floor).
  - **Blue Apex Super Boss**: survives a 2-floor drop; needs a **3-floor** drop (300 points a floor).
  - A falling monster crushes any monster directly below it (+200 chain bonus).
- **Oxygen** runs down as you work; what is left when the level is clear is a bonus. An extra miner at 5,000 points, then every 15,000.

# Features
- **Two Pictures** (F12):
  - **Hi-Res**: an upgraded EVA Space Miner with gold-visor helmet, twin O2 pack and plasma spade (standing, 4-frame walk following the distance moved, 4-frame back-view ladder climb, two-handed digging and filling, and hit recoil), three horned monster tiers (walking, smoothly climbing ladders, trapped, and tumbling as they fall), riveted steel girders with glowing plasma-cut holes, an orbital mining station with a ringed gas-giant planet, HDR bloom and up to 6 dynamic lights.
  - **BBC Micro**: authentic 1980 Space Panic / BBC Micro 8-bit pixel sprites (a 4-frame miner walk) on a jet-black field with crisp nearest-neighbour scaling, and a period block-letter title page in MODE 2 colours.
- **Real-Time 48 kHz Synthesiser**: polyBLEP square, warm low-pass triangle and sine voices and LFSR-noise percussion with hall reverb, an octave-lower A-minor orbital theme, a trapped-monster alert, digging and filling sounds and cascading fall whistles.
- **High Scores**: a top-8 table with 3-letter initials; the top three on the title page and the whole table on F5.

# Controls

The game starts with the keyboard only. **F8** (on the title page or when paused) chooses **KEYS** or **JOYSTICK**; the choice is remembered between runs, and **JOYSTICK** can only be selected when a controller is connected. The keyboard always works. This game has no mouse control.

- **Disconnect & battery alerts**: if a controller disconnects mid-game, Monsters pauses automatically and restores **JOYSTICK** when it reconnects. The **Controls (F6)** and **PAUSED** screens show battery level and charging status (or **NO CONTROLLER** when none is attached). When battery drops to 20% or below while unplugged, a non-blocking warning banner appears at the top of the screen and clears as soon as the controller is plugged in to charge.
- **Keyboard**: Arrow keys / WASD walk and climb, Space / Return dig or fill (does what is needed), J / Q / 1 dig, K / E / 2 fill, F2 / P / Esc pause.
- **PS5 DualSense / DualShock 4 / Xbox Controller** (F8 JOYSTICK): left stick or D-pad walk and climb, Cross / A dig or fill, Square / X / L1 / L2 dig, Circle / B / R1 / R2 fill, Options / Menu pause, with CoreHaptics rumble and DualSense light bar feedback.

Space, Return or F1 start a game; a click never does.

![The Controls page (F6)](../08_controls.png)

\pagebreak
# Function keys

Press a function key on the keyboard, or click it on the strip. Keys that can't be used are dimmed; a key that is on is blue.

| Key | What | Key | What |
|---|---|---|---|
| F1 | Play (Resume when paused) | F7 | Scoring page (title page) |
| F2 | Pause | F8 | Control: KEYS / JOYSTICK (title page or paused) |
| F3 | Sound on/off (also M) | F9 | Not used |
| F4 | Music on/off | F10 | Full screen (also F or ⌃⌘F) |
| F5 | High scores page (title page) | F11 | End game / back to the title page |
| F6 | Controls page (title page) | F12 | Hi-Res on/off (off is the BBC Micro picture; also G) |

# Installing a release
1. Download `Monsters-v2.3-macOS-arm64.dmg` (or the `.zip`) from the Releases page on GitHub. It needs a Mac with Apple silicon and macOS 14 or later.
2. Open the disk image and drag **Monsters.app** into **Applications**.
3. The app is ad hoc signed, not notarised: the first time, right-click **Monsters.app** and choose **Open** (or allow it in **System Settings › Privacy & Security**).

# Building & Running

Everything builds outside iCloud Drive, in `~/Developer/Builds/Monsters` (`MONSTERS_BUILD_DIR` to change it).

```
./bundle_app.sh
open ~/Developer/Builds/Monsters/Monsters.app
```

## Run Unit Tests

```
./run_tests.sh
```

Make release packages (DMG, zip, checksums in `~/Developer/Builds/Monsters/dist/`):

```
./package_release.sh 2.3
```

## Render Screenshots & Icon

```
~/Developer/Builds/Monsters/.build/release/MonstersApp --snapshot ~/Developer/Builds/Monsters/snapshots -controlMode keys
~/Developer/Builds/Monsters/.build/release/MonstersApp --icon assets/AppIcon.png
```

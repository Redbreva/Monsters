# Monsters (*Space Panic* Edition) — v2.7

A standalone native macOS arcade reimagining of the Acornsoft BBC Micro classic **Monsters** (*Space Panic* arcade), built in Swift with **AppKit**, **Metal**, **AVAudioEngine**, **GameController**, and **CoreHaptics** — with zero external dependencies.

The game is played in a fixed 4:3 picture over a strip of twelve red BBC Micro function keys, in **Hi-Res** or as an 8-bit **BBC Micro** picture. Version **2.4** brings the monsters to life: a proper walk, climbing seen from behind, and legs that kick when they are stuck in a hole, with a smoother Space Miner and a new app icon.

## Gallery

| Title page | BBC Micro title page |
|---|---|
| ![Title page](docs/00_title.png) | ![BBC Micro title page](docs/10_title_micro.png) |
| **Level 1 — Acorn Cyan Steel** | **Level 3 on the BBC Micro** |
| ![Level 1 — Acorn Cyan Steel](docs/02_level1.png) | ![Level 3 on the BBC Micro](docs/11_micro.png) |
| **Level 2 — Emerald Foundry** | **Level 3 — Crimson Reactor** |
| ![Level 2 — Emerald Foundry](docs/03_level2_emerald.png) | ![Level 3 — Crimson Reactor](docs/05_level3_crimson.png) |
| **Level 4 — Amber Scaffolding** | **High scores (F5)** |
| ![Level 4 — Amber Scaffolding](docs/04_level4_amber.png) | ![High scores (F5)](docs/07_high_scores.png) |
| **Stuck in the holes: red, green and blue** | **Climbing a ladder** |
| ![Three trapped monsters](docs/14_monsters.png) | ![A monster climbing](docs/15_monster_climbing.png) |
| **Controls (F6)** | **Scoring (F7)** |
| ![Controls (F6)](docs/08_controls.png) | ![Scoring (F7)](docs/09_scoring.png) |

## Downloads

| Release | What | Files |
|---|---|---|
| **v2.7** | Controller pause button fixed (this code) | `Monsters-v2.7-macOS-arm64.dmg`, `Monsters-v2.7-macOS-arm64.zip` |
| **v2.6** | Clearer title page and a clean start | `Monsters-v2.6-macOS-arm64.dmg`, `Monsters-v2.6-macOS-arm64.zip` |
| **v2.5** | Remembered display | `Monsters-v2.5-macOS-arm64.dmg`, `Monsters-v2.5-macOS-arm64.zip` |
| **v2.4** | New monster and Space Miner animation | `Monsters-v2.4-macOS-arm64.dmg`, `Monsters-v2.4-macOS-arm64.zip` |
| **v2.3** | The BBC frame and function-key strip | `Monsters-v2.3-macOS-arm64.dmg`, `Monsters-v2.3-macOS-arm64.zip` |
| **v2.2** | Earlier release | `Monsters-v2.2-macOS-arm64.dmg`, `Monsters-v2.2-macOS-arm64.zip` |
| **v2.1** | Earlier release | `Monsters-v2.1-macOS-arm64.dmg`, `Monsters-v2.1-macOS-arm64.zip` |
| **v2.0** | Earlier release | `Monsters-v2.0-macOS-arm64.dmg`, `Monsters-v2.0-macOS-arm64.zip` |

All are on the [Releases](../../releases) page. The app is ad hoc signed, not notarised: the first time, right-click **Monsters.app** and choose **Open** (or allow it in **System Settings › Privacy & Security**).

## What's New in v2.7

- **The controller's pause button works**: with JOYSTICK chosen on `F8`, pressing Options (or Menu) paused the game and resumed it at once, so it seemed to do nothing. Now it pauses, and a second press resumes.

## What Was New in v2.6

- **A clearer title page**: the lettering stands on dark panels, and in Hi-Res the scene behind it is darker and a little out of focus.
- **A clean start**: the key or button that starts a game is no longer also taken as your first move or shot in it.

## What Was New in v2.5

- **The game remembers your display**: it now starts in the BBC Micro picture the first time (it always started in Hi-Res), then in whichever you last chose with `F12`.

The game is unchanged.

## What Was New in v2.4

- **Trapped monsters have legs**: a monster stuck in a hole now hangs through the girder with its legs kicking below and its arms waving, faster as it is about to get out. The BBC Micro monsters kick too.
- **A proper monster walk**: 12 frames in which the legs swap over, matched to the distance covered so the feet stay put on the floor.
- **Monsters climb ladders** hand over hand, seen from behind, instead of walking up them sideways.
- **Stunned monsters** crouch at full size instead of shrinking.
- **A smoother Space Miner**: new art for walking, climbing, digging, filling and being caught, in one matching EVA suit.
- **New app icon**: a lighter background, and the whole monster.
- **Mac polish**: a **Game** menu with **Pause / Resume (F2)** and **End Current Game (F11)**, and a redesigned user guide.

## What Was New in v2.3

- **The BBC frame**: a fixed 4:3 picture (1024 × 768) over a strip of twelve red BBC function keys. The window is 1024 × 832 and keeps its shape when resized, with black bars round it. The side panels, the grid and the in-game menus have gone.
- **Score line**: SCORE, HIGH and LEVEL along the top of the picture; spare miners, the level's name, the monsters left and the oxygen gauge along the bottom.
- **Function keys**: **F1** Play / Resume, **F2** Pause, **F3** Sound, **F4** Music, **F5** High scores, **F6** Controls, **F7** Scoring, **F8** Control, **F10** Full screen, **F11** End game / Title, **F12** Hi-Res on/off. Keys that can't be used are dimmed; a key that is on is blue. Click them on the strip or press them on the keyboard. A macOS **Game** menu also offers **Pause / Resume (F2)** and **End Current Game (F11)**.
- **F8 chooses the control: KEYS or JOYSTICK**. Keyboard only to start with; the choice is remembered. Change it on the title page or when paused. **JOYSTICK** can only be selected when a controller is connected, disconnect auto-pauses and reconnect restores **JOYSTICK**, battery level shows on **Controls (F6)** and **PAUSED**, and a non-blocking low-battery banner appears at 20% or below (clearing immediately when charging). This game has no mouse control.
- **The pointer always stays visible**, and a click never starts a game: Space, Return or F1 do.
- **A new title page** (logo, PRESS SPACE OR F1 TO PLAY, the top three scores), **High scores**, **Controls** and **Scoring** pages on F5, F6 and F7, and a plain **PAUSED** screen.
- **A period BBC Micro title**: in the BBC Micro picture the title page has a blocky MONSTERS built from 8 × 8 character cells in MODE 2 colours, with its text in the BBC font.
- **A landscape play field** that fills the picture: 30 columns, with new ladder layouts on all six levels.
- **Deeper digging**: holes are a fixed width and get deeper with each shovelful (4 stages); the first shovelful lands at once. A dull clunk tells you when you can't dig there; with a ladder in front of you, you dig behind you; the bottom floor is solid.
- **New Hi-Res art** for the miner (standing, walking, digging, filling, climbing) and all three monsters (walking, trapped, tumbling as they fall), with a walk cycle driven by the distance moved. The BBC Micro miner has a 4-frame walk.
- **Two pictures, not three**: the Arcade CRT mode has gone; F12 switches between Hi-Res and the BBC Micro picture.
- **Fixed**: page backgrounds are solid (rectangles no longer fade at their edges), and the streaks behind the title logo have gone.
- **Smaller screenshots** (1024 px wide) in this README and the user guide.

## Key Features

### Visual & Audio Presentation

Rebuilt around an HDR Metal pipeline (`rgba16Float` scene buffer, 6-level Gaussian bloom, ACES filmic tone mapping) pairing high-resolution character art with an authentic 1980 *Space Panic* / BBC Micro 8-bit sprite set:

- **The BBC Frame**: a fixed 4:3 picture over a strip of twelve red BBC function keys, letterboxed when the window is resized or full screen, with the score line along the top and the spare miners, level name, monsters left and oxygen along the bottom.
- **High-Resolution Characters & Structures (Hi-Res)**: An upgraded EVA Space Miner with gold-visor helmet, twin O2 pack, and plasma excavation spade (`idle`, 4-frame `walk`, 4-frame back-view `climb`, two-handed `dig` and `fill`, and `hit` recoil, converted from sprite sheets by `tools/convert_sprite_sheets.py`), three distinct horned alien monster tiers (**Red Chomper**, **Green Brute Boss**, **Blue Apex Super Boss** a 12-frame walk, a back-view climb, kicking when trapped, stunned, and tumbling as they fall, animated by `tools/rig_monsters.py`), riveted Warren-truss steel decks with molten plasma-cut holes that deepen with each shovelful, a hazard-striped solid bottom floor, and a metallic **MONSTERS** marquee logo.
- **Orbital Mining Station & Dynamic Lighting**: Procedural deep-space cosmos, twinkling starfield, ringed gas-giant planet, station hull ribs, skylight beams, reactor pit glow, and up to 6 dynamic point lights illuminating the backdrop from plasma cuts, suit headlamps, trapped monsters, and chain-crush explosions.
- **Two Pictures** (`F12`):
  - **Hi-Res** — high-resolution characters, HDR bloom, dynamic lighting, subtle edge chromatic aberration, vignette, and fine film grain
  - **BBC Micro** — authentic 1980 *Space Panic* / BBC Micro 8-bit pixel sprites (a 4-frame miner walk) on a jet-black playfield with crisp nearest-neighbour scaling, with a period block-letter title page in MODE 2 colours (`BBCTitle.swift`)
- **Title Page & Pages**: logo, PRESS SPACE OR F1 TO PLAY and the top three scores, with **High scores** (F5), **Controls** (F6) and **Scoring** (F7) pages.
- **Real-Time 48 kHz Synthesiser**: Band-limited polyBLEP square, warm low-pass filtered triangle & sine voices, and LFSR-noise percussion with hall reverb, original octave-lower A-minor orbital synth theme, warm trapped-monster alert pulse, digging/filling SFX, a dull clunk where you can't dig, and cascading fall whistles.

### Classic Arcade Gameplay (`MonstersCore`)

- **6-Floor Steel Girder & Ladder Arena**: a landscape field 30 columns wide with 6 staggered level layouts and cycling level colour palettes.
- **Dig & Fill Trap Strategy**: Each shovelful takes a hole one stage deeper (4 stages; the first lands at once) and each fill puts it back a stage. With a ladder in front of you, you dig behind you; the bottom floor is solid. Lure monsters into the hole, then fill it to drop them!
- **3 Monster Tiers & Multi-Floor Cascades**:
  - **Red Chomper**: 1-floor drop kills (`100 pts`).
  - **Green Brute Boss**: Survives 1-floor drop (stunned); requires **2-floor** aligned drop (`200 × floors`).
  - **Blue Apex Super Boss**: Survives 2-floor drop; requires **3-floor** aligned drop (`300 × floors`).
  - Falling monsters crush any monster directly below on impact (`+200 pts` chain bonus).
- **Oxygen Timer & Bonus**: Remaining oxygen converts into bonus points on level clear; Extra Miner at `5,000` pts and every `15,000` pts thereafter.
- **High Scores**: a top-8 table with 3-letter initials, the top three on the title page and the whole table on F5.

## Controls

The game starts with the keyboard only. **F8** (on the title page or when paused) chooses **KEYS** or **JOYSTICK**; the choice is remembered between runs, and **JOYSTICK** can only be selected when a controller is connected. If a controller disconnects mid-game, the game pauses automatically and restores **JOYSTICK** when it reconnects. The **Controls (F6)** and **PAUSED** screens show battery level and charging status (or `NO CONTROLLER`), and a non-blocking low-battery banner appears at 20% or below while unplugged (clearing when plugged in to charge). The keyboard always works.

- **Keyboard**: `Arrows` / `WASD` walk & climb, `Space` / `Return` Smart Dig/Fill, `J` / `Q` / `1` Dig, `K` / `E` / `2` Fill, `F2` / `P` / `Esc` pause.
- **PS5 DualSense / DualShock 4 / Xbox Controller** (F8 JOYSTICK): Stick or D-pad walk & climb, `Cross`/`A` Smart Dig/Fill, `Square`/`X`/`L1`/`L2` Dig, `Circle`/`B`/`R1`/`R2` Fill, `Options`/`Menu` pause, plus `CoreHaptics` rumble and DualSense lightbar status feedback.

Space, Return or F1 start a game; a click never does.

### Function Keys

Press a function key on the keyboard, or click it on the strip. Keys that can't be used are dimmed; a key that is on is blue.

| Key | What | Key | What |
|---|---|---|---|
| `F1` | Play (Resume when paused) | `F7` | Scoring page (title page) |
| `F2` | Pause | `F8` | Control: KEYS / JOYSTICK (title page or paused) |
| `F3` | Sound on/off (also `M`) | `F9` | Not used |
| `F4` | Music on/off | `F10` | Full screen (also `F` or `⌃⌘F`) |
| `F5` | High scores page (title page) | `F11` | End game / back to the title page |
| `F6` | Controls page (title page) | `F12` | Hi-Res on/off (off is the BBC Micro picture; also `G`) |

## User Guide

The illustrated user guide, `Monsters_UserGuide.pdf`, is packed beside the app in the release downloads.

It is built from `docs/guide/Monsters_UserGuide.md` by `python3 docs/guide/build_guide.py` (it needs `wordcraft-cli`, and Swift to check the page layout). Edit the Markdown, not the PDF: the PDF is not kept in the repository, and `./package_release.sh` rebuilds it.

## Building & Testing

Everything builds outside iCloud Drive, in `~/Developer/Builds/Monsters` (`MONSTERS_BUILD_DIR` to change it).

```zsh
./bundle_app.sh
open ~/Developer/Builds/Monsters/Monsters.app
```

### Run Unit Tests

```zsh
./run_tests.sh
```

Make release packages (DMG, zip, checksums in `~/Developer/Builds/Monsters/dist/`):

```zsh
./package_release.sh 2.7
```

### Render Screenshots & Icon

```zsh
~/Developer/Builds/Monsters/.build/release/MonstersApp --snapshot ~/Developer/Builds/Monsters/snapshots -controlMode keys
~/Developer/Builds/Monsters/.build/release/MonstersApp --icon assets/AppIcon.png
```

### In a browser

`Web` builds the same game for a web browser, from the same source: see [Web/README.md](Web/README.md). It is not part of the
Mac downloads, and the Mac app doesn't need it.

## Project Structure

| Path | What |
|---|---|
| `Sources/MonstersCore/` | The game: engine (`GameEngine.swift`), entities, the floor layouts (`LevelLayouts.swift`), high scores |
| `Sources/MonstersApp/` | The Mac app: Metal renderer and shaders (`Renderer.swift`, `Shaders.swift`), the BBC frame and function-key strip (`BBCFrame.swift`), the BBC Micro title (`BBCTitle.swift`), art and sprite atlas, screens and effects, audio, input, app icon and `--snapshot` |
| `Web/` | The browser version: its own shaders and settings; the rest is shared, in BBCGameKit |
| `Tests/MonstersCoreTests/` | The tests |
| `assets/` | The app icon |
| `docs/` | The gallery pictures, and `guide/` (the user guide's source) |
| `tools/` | `convert_sprite_sheets.py` (Pillow): turns green-screen sprite sheets into the Hi-Res sprites; `rig_monsters.py` (Pillow, numpy, OpenCV): bends the monster art at its joints to make the animation frames |
| `bundle_app.sh`, `run_tests.sh`, `package_release.sh` | Build the app, run the tests, make the release downloads |

# Monsters (*Space Panic* Edition) — v2.2

A standalone native macOS arcade reimagining of the Acornsoft BBC Micro classic **Monsters** (*Space Panic* arcade), built in Swift with **AppKit**, **Metal**, **AVAudioEngine**, **GameController**, and **CoreHaptics** — with zero external dependencies.

## Gallery

| Title screen | Level 1 — Acorn Cyan Steel | Level 2 — Emerald Foundry |
|---|---|---|
| ![Title screen](docs/00_title.png) | ![Level 1 — Acorn Cyan Steel](docs/02_level1.png) | ![Level 2 — Emerald Foundry](docs/03_level2_emerald.png) |

| Level 4 — Amber Scaffolding | Level 3 — Crimson Reactor (CRT) | BBC Micro |
|---|---|---|
| ![Level 4 — Amber Scaffolding](docs/04_level4_amber.png) | ![Level 3 — Crimson Reactor (CRT)](docs/10_crt.png) | ![BBC Micro](docs/11_micro.png) |

## Downloads

| Release | What | Files |
|---|---|---|
| **v2.2** | Current version (this code) | `Monsters-v2.2-macOS-arm64.dmg`, `Monsters-v2.2-macOS-arm64.zip` |
| **v2.1** | Previous release | `Monsters-v2.1-macOS-arm64.dmg`, `Monsters-v2.1-macOS-arm64.zip` |
| **v2.0** | Earlier release | `Monsters-v2.0-macOS-arm64.dmg`, `Monsters-v2.0-macOS-arm64.zip` |

Both are on the [Releases](../../releases) page. The app is ad hoc signed, not notarised: the first time, right-click **Monsters.app** and choose **Open** (or allow it in **System Settings › Privacy & Security**).

## Key Features

### Visual & Audio Presentation

Rebuilt around an HDR Metal pipeline (`rgba16Float` scene buffer, 6-level Gaussian bloom, ACES filmic tone mapping) pairing PS5-ready 3D CG character art with an authentic 1980 *Space Panic* / BBC Micro 8-bit sprite set:

- **High-Resolution 3D CG Characters & Structures (Modern HD)**: Detailed 3D-rendered EVA Space Miner with gold-visor helmet, twin O2 pack, and amber/cyan plasma excavation spade (`walk`, `climb`, `dig`, `fill`), three distinct horned alien monster tiers (**Red Chomper**, **Green Brute Boss**, **Blue Apex Super Boss** with patrolling, trapped, falling, and stunned poses), riveted Warren-truss steel decks with molten plasma-cut trap openings, hazard-striped floor 5 bedrock, and a riveted metallic **MONSTERS** marquee logo.
- **Orbital Mining Station & Dynamic Lighting**: Procedural deep-space cosmos, twinkling starfield, ringed gas-giant planet, station hull ribs, skylight beams, reactor pit glow, and up to 6 dynamic point lights illuminating the backdrop from plasma cuts, suit headlamps, trapped monsters, and chain-crush explosions.
- **Three Display Modes** (`G` key or Display menu):
  - **Modern HD** — high-resolution 3D CG characters, HDR bloom, dynamic lighting, subtle edge chromatic aberration, vignette, and fine film grain
  - **Arcade CRT** — authentic 1980 *Space Panic* / BBC Micro 8-bit pixel sprites with nearest-neighbor crispness, barrel curvature, scanlines, RGB aperture grille mask, and phosphor glow
  - **BBC Micro** — authentic 1980 *Space Panic* / BBC Micro 8-bit pixel sprites on a jet-black arcade playfield with crisp nearest-neighbor scaling
- **Real-Time 48 kHz Synthesiser**: Band-limited polyBLEP square, warm low-pass filtered triangle & sine voices, and LFSR-noise percussion with hall reverb, original octave-lower A-minor orbital synth theme, warm trapped-monster alert pulse, digging/filling SFX, and cascading fall whistles.

### Classic Arcade Gameplay (`MonstersCore`)

- **6-Floor Steel Girder & Ladder Arena** with 6 staggered sector layouts and cycling sector colour palettes.
- **Dig & Fill Trap Strategy**: Dig floor traps anywhere except ladder junctions and bedrock floor 5; lure monsters into the breach, then fill the hole to drop them!
- **3 Monster Tiers & Multi-Floor Cascades**:
  - **Red Chomper**: 1-floor drop kills (`100 pts`).
  - **Green Brute Boss**: Survives 1-floor drop (stunned); requires **2-floor** aligned drop (`200 × floors`).
  - **Blue Apex Super Boss**: Survives 2-floor drop; requires **3-floor** aligned drop (`300 × floors`).
  - Falling monsters crush any monster directly below on impact (`+200 pts` chain bonus).
- **Oxygen Timer & Bonus**: Remaining oxygen converts into bonus points on sector clear; Extra Miner at `5,000` pts and every `15,000` pts thereafter.

## Controls

- **Keyboard**: `Arrows` / `WASD` walk & climb, `Space` / `Return` Smart Dig/Fill, `J` / `Q` / `1` Dig, `K` / `E` / `2` Fill, `P` / `Esc` pause, `G` cycle display mode, `M` mute, `F` fullscreen.
- **Mouse / Trackpad**: Cursor guides Hero horizontally and climbs nearby ladders; Left-click (hold) = Smart Dig/Fill, Right-click (hold) = Fill.
- **PS5 DualSense / DualShock 4 / Xbox Controller**: Stick or D-pad walk & climb, `Cross`/`A` Smart Dig/Fill, `Square`/`X`/`L1`/`L2` Dig, `Circle`/`B`/`R1`/`R2` Fill, `Options`/`Menu` pause, plus `CoreHaptics` rumble and DualSense lightbar status feedback.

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
./package_release.sh 2.2
```

### Render Screenshots & Icon

```zsh
~/Developer/Builds/Monsters/.build/release/MonstersApp --snapshot ~/Developer/Builds/Monsters/snapshots
~/Developer/Builds/Monsters/.build/release/MonstersApp --icon assets/AppIcon.png
```

## Project Structure

| Path | What |
|---|---|
| `Sources/MonstersCore/` | The game: engine (`GameEngine.swift`), entities, the floor layouts (`LevelLayouts.swift`), high scores |
| `Sources/MonstersApp/` | The Mac app: Metal renderer and shaders (`Renderer.swift`, `Shaders.swift`), art and sprite atlas, screens and effects, audio, input, app icon and `--snapshot` |
| `Tests/MonstersCoreTests/` | The tests |
| `assets/` | The app icon |
| `docs/` | The gallery pictures, and `guide/` (the user guide's source) |
| `bundle_app.sh`, `run_tests.sh`, `package_release.sh` | Build the app, run the tests, make the release downloads |

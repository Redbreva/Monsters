# Monsters (Space Panic Edition — macOS Native)

A standalone, native macOS recreation of the BBC Micro classic **Monsters** (Acornsoft / *Space Panic* arcade), built in Swift with **AppKit**, **Metal**, **AVAudioEngine**, **GameController**, and **CoreHaptics** — with zero external dependencies.

## Features

- **Authentic *Monsters / Space Panic* Gameplay**:
  - **6-Floor Steel Girder & Ladder Arena** with 6 staggered level layouts and cycling level color palettes.
  - **Dig & Fill Trap Strategy**: Dig holes anywhere except ladder junctions and the bottom bedrock floor; lure monsters in, then fill the hole to drop them!
  - **3 Monster Tiers & Multi-Floor Cascades**:
    - **Red Monster**: 1-floor drop kills (`100 pts`).
    - **Green Boss**: Survives 1-floor drop (stunned); requires **2-floor** aligned drop (`200 × floors`).
    - **Blue Super Boss**: Survives 2-floor drop; requires **3-floor** aligned drop (`300 × floors`).
    - Falling monsters also crush any monster directly below on impact (`+200 pts` chain bonus).
  - **Oxygen Timer & Bonus**: Drains continuously with low-oxygen alert; remaining oxygen converts to bonus points on level clear; Extra Life at `5,000` pts and every `15,000` pts thereafter; persistent Top-8 3-initial high-score table (`~/Library/Application Support/Monsters/highscores.json`).
- **Two-Pass Retina Metal Renderer**:
  - `1440×1536` `rgba16Float` HDR offscreen pipeline at up to 120 FPS with phosphor bloom and 3 display modes (`G` or **View** menu): **Phosphor HD**, **Arcade CRT**, and **Pure Crisp**.
- **Native 48 kHz Stereo BBC/Arcade Audio**:
  - Real-time procedural synthesis: girder footsteps, ladder clinks, LFSR digging & filling sounds, frantic trapped-monster warble, descending fall slide-whistle, low-oxygen beeps, and level/oxygen chimes.
- **Full Multi-Device Controls**:
  - **Mouse / Trackpad**: Guide the Space Explorer toward the cursor (moves horizontally and climbs nearby ladders above/below); Left-click (hold) = Smart Dig/Fill, Right-click (hold) = Fill.
  - **Keyboard**: `Arrow Keys` or `WASD` move/climb, `Space`/`Return` Smart Dig/Fill, `J`/`Q`/`1` Dig, `K`/`E`/`2` Fill, `P`/`Esc` Pause, `G` Display Mode, `M` Mute, `F` Fullscreen.
  - **PS5 DualSense / DualShock 4 & Xbox Wireless (Bluetooth)**: Stick or D-pad to move/climb; `Square`/`X` or `L1`/`LB` or `L2`/`LT` to Dig; `Circle`/`B` or `R1`/`RB` or `R2`/`RT` to Fill; `Cross`/`A` for Smart Dig/Fill; `Options`/`Menu` to Pause; plus `CoreHaptics` rumble and dynamic DualSense lightbar colors.

## Building & Running

```zsh
./bundle_app.sh
open "Monsters.app"
```

### Run Unit Tests
```zsh
swift test
```

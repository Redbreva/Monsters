---
title: Monsters
subtitle: macOS Native Edition — Version 2.5
cover: ../02_level1.png
cover_alt: Monsters Level 1 Acorn Cyan Steel in Hi-Res
palette: 37474F 5F7D8C ECEFF1
---
Dig holes in the girders of an orbital mining station, lure patrolling aliens into the plasma-cut gaps, and fill them back in to send the monsters plummeting to the deck below.

Play in the **2027 Hi-Res** edition with an upgraded EVA Space Miner, horned alien tiers, and a ringed gas-giant backdrop, or switch live (**F12**) to the crisp **BBC Micro** 8-bit pixel picture. Supports keyboard and DualSense / Xbox game controllers.

# Background

Acornsoft's **Monsters** brought the tense trap-and-drop gameplay of the arcade classic *Space Panic* to the BBC Micro. Timing every shovelful and lining up multi-floor drops through aligned holes makes every level a frantic tactical puzzle.

This native macOS edition preserves all six orbital girder layouts inside the standard BBC function-key frame, upgrading the miner and station with HDR lighting, smooth multi-frame walk/climb/dig animations, and full DualSense / Xbox controller protection.

# Gallery

| ![Title page (Hi-Res)](../00_title.png) | ![BBC Micro title page](../10_title_micro.png) |
|---|---|
| ![Level 1 — Acorn Cyan Steel](../02_level1.png) | ![Level 3 on the BBC Micro](../11_micro.png) |
| ![Level 2 — Emerald Foundry](../03_level2_emerald.png) | ![Level 4 — Amber Scaffolding](../04_level4_amber.png) |

# How to Play

- **Goal:** Eliminate every hostile monster across all six girder levels by digging traps in front of them and filling the holes back in once they fall inside.
- **Digging & Filling:** Every hole is the same width and takes **four shovelfuls** to open completely (if a ladder sits directly in front of you, you dig behind you instead; the bottom floor is solid). Fill a hole with a trapped monster inside to drop it straight through. Be quick: the faster its legs kick, the sooner it climbs out.
- **The Monsters:**
  - **Red Chomper:** Defeated by a **1-floor** drop (**100 pts** per floor).
  - **Green Brute Boss:** Stunned by 1 floor; needs a **2-floor** drop through aligned holes (**200 pts** per floor).
  - **Blue Apex Super Boss:** Needs a **3-floor** drop (**300 pts** per floor).
  - **Chain Crush:** A falling monster crushes any monster directly below it (**+200 bonus**).
- **Oxygen & Extra Lives:** Oxygen runs down steadily; whatever remains when the level clears converts to a bonus. Earn an extra miner at **5,000 points**, then every **15,000 points**.

![The Scoring page (F7)](../09_scoring.png)

\pagebreak

# The Screen & Function Keys

The game fills a fixed **4:3 picture (1024 × 768)** above a strip of twelve red BBC function keys, inside an aspect-locked window that letterboxes cleanly in full screen.

- **Top bar:** your **SCORE** (left), the **HIGH** score (centre), and the current **LEVEL** (right).
- **Bottom bar:** spare miners (left), the level's name (such as *Acorn Cyan Steel* or *Emerald Foundry*), **HOSTILES** remaining, and your **OXYGEN** gauge (right).
- **Function-key strip:** press a function key or click it directly. Blue keys are active; dimmed keys are unavailable right now.

## Function Keys

| Key | What It Does |
|---|---|
| F1 | **PLAY** from the title screen; **RESUME** when paused |
| F2 | **PAUSE** and resume gameplay |
| F3 | **SOUND** effects on / off (also **M**) |
| F4 | **MUSIC** on / off |
| F5 | **HI-SCORES:** view the top 8 scores (title screen) |
| F6 | **CONTROLS:** view keyboard and controller bindings and battery level (title screen) |
| F7 | **SCORING:** view monster drop rules and values (title screen) |
| F8 | **CONTROL:** switch between **KEYS** and **JOYSTICK** (title screen or paused) |
| F9 | Not used |
| F10 | **FULLSCRN:** toggle full screen (also **F** or **⌃⌘F**) |
| F11 | **END GAME / TITLE:** end the current run and return to the title screen |
| F12 | **HI-RES:** switch live between **2027 Hi-Res** and **BBC Micro** modes (also **G**) |

# Controls & Game Controllers

The keyboard always works. When a DualSense or Xbox controller is connected, press **F8** (on the title screen or while paused) to switch to **JOYSTICK** mode with CoreHaptics rumble and DualSense light-bar feedback. If a controller disconnects or runs flat mid-game, **Monsters pauses automatically** — reconnect to resume straight back on controller, or keep playing on keyboard. The **Controls (F6)** and **PAUSED** screens display controller battery percentage and charging status, and a non-blocking low-battery banner appears at **20% or below**. You can also pause or end a game from the **Game** menu in the macOS menu bar.

| Action | Keyboard | DualSense / Xbox (F8 JOYSTICK) |
|---|---|---|
| Start | Space, Return, or F1 | ✕ / A |
| Walk & climb | Arrow keys or W A S D | Left stick or D-pad |
| Smart dig / fill | Space or Return | ✕ / A |
| Dig | J, Q, or 1 | □, L1, or L2 / X, LB, or LT |
| Fill | K, E, or 2 | ○, R1, or R2 / B, RB, or RT |
| Pause / Resume | F2, Esc, or P | Options / Menu |

![The Controls page (F6)](../08_controls.png)

# Display, Audio & Saves

- **Display Modes:** Press **F12** (or **⌘G**) at any time to switch between **Hi-Res** (EVA Space Miner with gold visor and plasma spade, riveted steel girders, glowing plasma-cut holes, ringed gas giant, HDR bloom, dynamic lighting) and **BBC Micro** (authentic 8-bit pixel sprites on jet black with nearest-neighbour scaling and MODE 2 block title). The first time you play, the game starts in the BBC Micro picture; after that it starts in whichever you used last.
- **Audio:** Real-time 48 kHz synthesis featuring an octave-lower A-minor orbital theme, warm filtered triangle and sine voices, trapped-monster alerts, digging/filling sounds, and cascading fall whistles.
- **High Scores:** Top 8 scores with 3-letter initials are saved automatically to `~/Library/Application Support/Monsters/highscores.json`.

# Credits

- **Original game:** *Monsters* (Acornsoft, BBC Micro), inspired by *Space Panic* (1980, Universal).
- **macOS Edition:** Native Swift, AppKit, Metal, AVFoundation, GameController, and CoreHaptics build with zero external runtime dependencies.
